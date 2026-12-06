#!/usr/bin/env bash
# Proves prod-smoke.sh goes red on each failure it exists to catch, against a
# local mock API (mock_api.py), never the live project.
#
#   bash scripts/smoke/tests/prod-smoke-test.sh
set -u
ROOT=$(cd "$(dirname "$0")/../../.." && pwd)
HERE="$ROOT/scripts/smoke/tests"
FAILS=0
PORT=$((20000 + RANDOM % 20000))
TMP=$(mktemp -d)
trap 'kill $SRV 2>/dev/null; rm -rf "$TMP"' EXIT

cat > "$TMP/targets.txt" <<T
table profiles
view doubles_standings
rpc username_available {"p_username":""}
rpc current_singles_season {}
rpc counter_challenge {"p_challenge_id":"00000000-0000-0000-0000-000000000000","p_ids":[]}
T
cat > "$TMP/allow.txt" <<A
rpc username_available 200  # intended
rpc current_singles_season 200  # known
A

# Every edge function directory, answering as it should when closed.
edge_ok() {
  local first=1
  for d in "$ROOT"/supabase/functions/*/; do
    n=$(basename "$d"); case $n in _*) continue;; esac
    case $n in
      storekit_notifications|sign-in|password-reset) code=400 ;;
      storekit_history) code=403 ;;
      *) code=401 ;;
    esac
    [ $first = 1 ] || printf ','; first=0
    printf '"POST /functions/v1/%s":[%s,{}]' "$n" "$code"
  done
}

run_case() {  # NAME EXPECT(red|green|error) EXTRA_ROUTES_JSON [MIN_TARGETS]
  local name=$1 expect=$2 extra=$3 min=${4:-3} rc
  printf '{"GET /rest/v1/":[200,{}],"GET /rest/v1/rpc/username_available":[200,true],%s%s}' \
    "$(edge_ok)" "${extra:+,$extra}" > "$TMP/routes.json"
  python3 -I "$HERE/mock_api.py" "$PORT" "$TMP/routes.json" & SRV=$!
  for _ in $(seq 50); do curl -s -o /dev/null "http://127.0.0.1:$PORT/" && break; sleep 0.1; done
  ( cd "$ROOT" && SUPABASE_URL="http://127.0.0.1:$PORT" SUPABASE_KEY=sb_publishable_test \
      SMOKE_TARGETS="$TMP/targets.txt" SMOKE_ALLOW="$TMP/allow.txt" SMOKE_MIN_TARGETS="$min" \
      NO_PROXY=127.0.0.1 no_proxy=127.0.0.1 bash scripts/smoke/prod-smoke.sh > "$TMP/out" 2>&1 ); rc=$?
  kill $SRV 2>/dev/null; wait $SRV 2>/dev/null
  if { [ "$expect" = red ] && [ $rc -eq 1 ]; } || { [ "$expect" = green ] && [ $rc -eq 0 ]; } \
     || { [ "$expect" = error ] && [ $rc -eq 2 ]; }; then
    echo "  ok    $name ($expect)"
  else
    echo "  FAIL  $name: expected $expect, smoke exited $rc"; sed 's/^/        /' "$TMP/out"; FAILS=1
  fi
}

# Green also proves no function is called with POST: the mock answers 418 to that.
run_case "all closed, one allowed"        green ''
run_case "table leaks rows"               red   '"GET /rest/v1/profiles":[200,[{"id":"x"}]]'
run_case "table open but empty"           red   '"GET /rest/v1/profiles":[200,[]]'
run_case "view missing on prod"           red   '"GET /rest/v1/doubles_standings":[404,{}]'
run_case "function runs signed out"       red   '"GET /rest/v1/rpc/counter_challenge":[200,"x"]'
run_case "allowed fn answers other code"  red   '"GET /rest/v1/rpc/current_singles_season":[500,{}]'
run_case "edge function open"             red   '"POST /functions/v1/delete_account":[200,{}]'
run_case "edge not deployed"              red   '"POST /functions/v1/delete_account":[404,{}]'
run_case "webhook verify_jwt flipped on"  red   '"POST /functions/v1/storekit_notifications":[401,{}]'
run_case "API down"                       red   '"GET /rest/v1/":[503,{}]'
run_case "admin fn loses own check"      red   '"POST /functions/v1/storekit_history":[200,{}]'
run_case "key rejected (all 401)"        error '"GET /rest/v1/rpc/username_available":[401,{"message":"Invalid API key"}]'
run_case "target list too short"         error '' 150
run_case "send-push behind the gateway"  red   '"POST /functions/v1/send-push":[401,{"code":"UNAUTHORIZED_NO_AUTH_HEADER","message":"Missing authorization header"}]'

# check-targets.py: a migration's new public function must be in targets.txt.
mkdir -p "$TMP/mig"
printf 'create function public.brand_new(p uuid) returns int as $$ select 1 $$ language sql;\n' > "$TMP/mig/a.sql"
if python3 -I "$ROOT/scripts/smoke/check-targets.py" "$TMP/mig" "$TMP/targets.txt" >/dev/null; then
  echo "  FAIL  check-targets missed a new function"; FAILS=1
else echo "  ok    check-targets: new function not listed (red)"; fi
printf 'create or replace function public.counter_challenge(p uuid) returns int as $$ select 1 $$ language sql;\ncreate function public.t() returns trigger as $$ begin return new; end $$ language plpgsql;\ncreate table other.x(a int);\n-- create table public.in_a_comment(a int);\n' > "$TMP/mig/a.sql"
if python3 -I "$ROOT/scripts/smoke/check-targets.py" "$TMP/mig" "$TMP/targets.txt" >/dev/null; then
  echo "  ok    check-targets: listed, trigger, other schema, comment (green)"
else echo "  FAIL  check-targets flagged a listed/trigger/other-schema/comment object"; FAILS=1; fi

exit $FAILS
