#!/usr/bin/env bash
# prod-smoke.sh: what a signed-out holder of the app's public key can reach on
# the LIVE Supabase project. Read-only. Needs only curl and jq, and only the
# publishable key that already ships inside the iOS app.
#
#   bash scripts/smoke/prod-smoke.sh
#   SUPABASE_URL=... SUPABASE_KEY=... bash scripts/smoke/prod-smoke.sh   # another project
#
# Catches "the migration went up but the permission didn't". Every public
# table, view and function in scripts/smoke/targets.txt, and every edge
# function in supabase/functions/, is called with no user signed in:
#
#   401/403        closed: pass.
#   200 with rows  from a table or view, a signed-out caller read data: FAIL,
#                  never allowlisted. (A function's rows are judged like any
#                  other answer: it may compute them from its arguments.)
#   404            the object is not on this project (a migration that never
#                  reached production): FAIL.
#   anything else  the call got past the permission check: FAIL, unless
#                  scripts/smoke/allow.txt lists that object and that status
#                  with a reason (known and accepted, or known debt).
#
# Calls cannot change data, even if a permission is wrong: every table, view
# and function is called with GET, which PostgREST runs in a read-only
# transaction (a function that writes fails there instead of committing).
# Function arguments are placeholders that match no row (nil UUID, empty
# text). Edge functions get an empty JSON body. Only reads are tested: anon
# INSERT/UPDATE/DELETE on tables is covered by the local grant probes.
# On a failure only the status and the error code/message are printed, never
# returned rows, so a leak doesn't end up in the CI log.
#
# Exit 1 on any FAIL, 2 if the script itself cannot run (including a key the
# project rejects, which would otherwise make every call look "refused").
set -u
cd "$(dirname "$0")/../.." || exit 2
URL=${SUPABASE_URL:-https://nkkgpoohmndngvivttdc.supabase.co}
KEY=${SUPABASE_KEY:-$(grep -o 'sb_publishable_[A-Za-z0-9_-]*' Volee/SupabaseClient.swift | head -1)}
TARGETS=${SMOKE_TARGETS:-scripts/smoke/targets.txt}
ALLOW=${SMOKE_ALLOW:-scripts/smoke/allow.txt}
[ -n "$KEY" ] || { echo "No publishable key found in Volee/SupabaseClient.swift"; exit 2; }
command -v jq >/dev/null || { echo "jq is required"; exit 2; }
[ -f "$TARGETS" ] || { echo "No $TARGETS"; exit 2; }

FAIL=0; PASS=0; KNOWN=0
BODY=$(mktemp); trap 'rm -f "$BODY"' EXIT

# allowed KIND NAME CODE -> prints the reason when allow.txt accepts it
allowed() {
  [ -f "$ALLOW" ] || return 1
  awk -v k="$1" -v n="$2" -v c="$3" '
    /^[[:space:]]*(#|$)/ {next}
    $1==k && $2==n { split($3, codes, ","); for (i in codes) if (codes[i]==c) { $1=$2=$3=""; sub(/^[[:space:]]*#?[[:space:]]*/, ""); print; found=1; exit } }
    END { exit !found }' "$ALLOW"
}

# call METHOD PATH [DATA] -> sets CODE, body in $BODY. 000 = no full answer
# (a transfer cut short is never judged on a partial body).
call() {
  : > "$BODY"
  local args=(-s -o "$BODY" -w '%{http_code}' --max-time 20 -X "$1" "$URL$2" -H "apikey: $KEY")
  [ $# -ge 3 ] && args+=(-H 'Content-Type: application/json' --data "$3")
  CODE=$(curl "${args[@]}") || CODE=000
}

# JSON args -> query string for a GET. Arrays become the Postgres literal {}.
query() {
  jq -r 'to_entries | map("\(.key)=" + (.value | if type=="array" then "{}" elif type=="object" then tojson elif type=="string" then . else tostring end | @uri)) | join("&")' <<<"$1"
}

# Status and error code/message only: never echo returned rows.
brief() { jq -r 'if type=="object" then ([.code, .message] | map(select(.)) | map(tostring) | join(": ")) else "" end' "$BODY" 2>/dev/null | head -c 160; }

# A gateway refusal (verify_jwt on), as opposed to the function's own.
gateway_refusal() { grep -qiE 'UNAUTHORIZED_|authorization header|Invalid JWT' "$BODY"; }

has_rows() { jq -e 'type=="array" and length>0' "$BODY" >/dev/null 2>&1; }

judge() {  # KIND NAME
  local kind=$1 name=$2 reason
  if [ "$CODE" = 401 ] || [ "$CODE" = 403 ]; then
    PASS=$((PASS+1)); return
  fi
  if [ "$kind" != rpc ] && [ "$CODE" = 200 ] && has_rows; then
    echo "FAIL  $kind $name: 200 WITH ROWS for a signed-out caller"; FAIL=1; return
  fi
  if [ "$CODE" = 404 ]; then
    echo "FAIL  $kind $name: 404, not on this project (unapplied migration?)"; FAIL=1; return
  fi
  if reason=$(allowed "$kind" "$name" "$CODE"); then
    echo "known $kind $name: $CODE ($reason)"; KNOWN=$((KNOWN+1)); return
  fi
  echo "FAIL  $kind $name: $CODE, not refused. $(brief)"; FAIL=1
}

# The API must answer, and accept the key, or every 401 below means nothing:
# a revoked or mistyped key gets 401 everywhere and would look all "closed".
call GET /rest/v1/
case $CODE in 000|5*) echo "FAIL  the API did not answer ($CODE)"; exit 1;; esac
call GET "/rest/v1/rpc/username_available?p_username=smoke-test-probe"
if [ "$CODE" != 200 ]; then
  echo "ERROR the key was not accepted: username_available (open to signed-out callers on purpose) answered $CODE. $(brief)"
  exit 2
fi

# A short or empty target list would pass trivially.
N=$(grep -cE '^(table|view|rpc) ' "$TARGETS")
MIN=${SMOKE_MIN_TARGETS:-150}
[ "$N" -ge "$MIN" ] || { echo "ERROR only $N targets in $TARGETS (expected at least $MIN)"; exit 2; }

while read -r kind name rest; do
  case $kind in ''|\#*) continue;; esac
  case $kind in
    table|view) call GET "/rest/v1/$name?select=*&limit=1" ;;
    rpc)
      q=$(query "$rest") || { echo "FAIL  rpc $name: bad arguments in $TARGETS"; FAIL=1; continue; }
      call GET "/rest/v1/rpc/$name${q:+?$q}" ;;
    *) echo "FAIL  unknown target kind '$kind' in $TARGETS"; FAIL=1; continue ;;
  esac
  judge "$kind" "$name"
done < "$TARGETS"

# Edge functions: every directory, so a new function cannot be forgotten.
# verify_jwt=true (the default): the gateway must answer 401.
# verify_jwt=false: the function runs and must refuse on its own. Its status
# is pinned here, because a 401 from one of these would mean verify_jwt was
# flipped back on and Apple's webhook (or signed-out sign-in) silently broke.
nojwt_expect() {
  case $1 in
    storekit_notifications) echo 400 ;;  # no signedPayload
    send-push)              echo 401 ;;  # no x-push-secret (its own 401, not the gateway's)
    sign-in)                echo 400 ;;  # no username/password
    password-reset)         echo 400 ;;  # no action
    storekit_history)       echo 403 ;;  # admin web page calls it; refuses non-admins itself
  esac
}
NOJWT=$(awk '/^\[functions\./ {gsub(/^\[functions\.|\]$/, ""); f=$0} /verify_jwt *= *false/ {print f}' supabase/config.toml)
for dir in supabase/functions/*/; do
  name=$(basename "$dir")
  case $name in _*) continue;; esac
  call POST "/functions/v1/$name" '{}'
  if printf '%s\n' "$NOJWT" | grep -qx "$name"; then
    want=$(nojwt_expect "$name")
    if [ -z "$want" ]; then
      echo "FAIL  edge $name: verify_jwt=false but prod-smoke.sh has no expected status for it"; FAIL=1
    elif gateway_refusal; then
      echo "FAIL  edge $name: the gateway refused it ($CODE), so verify_jwt is on in production"; FAIL=1
    elif [ "$CODE" = "$want" ]; then PASS=$((PASS+1))
    else echo "FAIL  edge $name: $CODE, expected $want (verify_jwt=false, refuses by itself)"; FAIL=1
    fi
  else
    if [ "$CODE" = 401 ]; then PASS=$((PASS+1))
    elif [ "$CODE" = 404 ]; then echo "FAIL  edge $name: 404, not deployed"; FAIL=1
    else echo "FAIL  edge $name: $CODE, expected 401 from the gateway"; FAIL=1
    fi
  fi
done

echo "closed: $PASS, known exceptions: $KNOWN, $( [ $FAIL = 0 ] && echo 'no failures' || echo 'FAILURES above')"
exit $FAIL
