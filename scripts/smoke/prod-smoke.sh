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
# Calls cannot change data. Tables and views are read with GET. A function is
# called with placeholder arguments that match no row (nil UUID, empty text),
# and one with no arguments is called with GET, which PostgREST runs in a
# read-only transaction. Edge functions get an empty JSON body.
#
# Exit 1 on any FAIL, 2 if the script itself cannot run.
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

# call METHOD PATH [DATA] -> sets CODE, body in $BODY. 000 = no answer.
call() {
  local args=(-s -o "$BODY" -w '%{http_code}' --max-time 20 -X "$1" "$URL$2" -H "apikey: $KEY")
  [ $# -ge 3 ] && args+=(-H 'Content-Type: application/json' --data "$3")
  CODE=$(curl "${args[@]}") || CODE=${CODE:-000}
}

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
  echo "FAIL  $kind $name: $CODE, not refused. $(head -c 200 "$BODY" | tr '\n' ' ')"; FAIL=1
}

# The API must answer at all, or every line below means nothing.
call GET /rest/v1/
case $CODE in 000|5*) echo "FAIL  the API did not answer ($CODE)"; exit 1;; esac

while read -r kind name rest; do
  case $kind in ''|\#*) continue;; esac
  case $kind in
    table|view) call GET "/rest/v1/$name?select=*&limit=1" ;;
    rpc)
      if [ "$rest" = "{}" ]; then call GET "/rest/v1/rpc/$name"
      else call POST "/rest/v1/rpc/$name" "$rest"; fi ;;
    *) echo "FAIL  unknown target kind '$kind' in $TARGETS"; FAIL=1; continue ;;
  esac
  judge "$kind" "$name"
done < "$TARGETS"

# Edge functions: every directory, so a new function cannot be forgotten.
# verify_jwt=true (the default): the gateway must answer 401.
# verify_jwt=false: the function runs and must refuse on its own. Its status
# is pinned here, because a 401 from one of these would mean verify_jwt was
# flipped back on and Apple's webhook (or signed-out sign-in) silently broke.
declare -A NOJWT_EXPECT=(
  [storekit_notifications]=400   # no signedPayload
  [send-push]=401                # no x-push-secret
  [sign-in]=400                  # no username/password
  [password-reset]=400           # no action
  [storekit_history]=403         # admin web page calls it; refuses non-admins itself
)
NOJWT=$(awk '/^\[functions\./ {gsub(/^\[functions\.|\]$/, ""); f=$0} /verify_jwt *= *false/ {print f}' supabase/config.toml)
for dir in supabase/functions/*/; do
  name=$(basename "$dir")
  case $name in _*) continue;; esac
  call POST "/functions/v1/$name" '{}'
  if printf '%s\n' "$NOJWT" | grep -qx "$name"; then
    want=${NOJWT_EXPECT[$name]:-}
    if [ -z "$want" ]; then
      echo "FAIL  edge $name: verify_jwt=false but prod-smoke.sh has no expected status for it"; FAIL=1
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
