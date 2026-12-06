#!/usr/bin/env bash
# runs-in: ci
# accept_open_race.sh: 12 players accept the same open challenge at the same
# moment. Rule: an open challenge has one opponent. Exactly one accept may
# succeed, the challenge ends accepted by that one player, and the other 11
# are told it's taken.
#
#   DB_URL=postgresql://postgres:postgres@127.0.0.1:54322/postgres bash tests/sql/accept_open_race.sh
#
# Writes committed rows (each racer needs its own session), all under fixed
# throwaway ids, and removes them at the end. Prints PASS or FAIL lines.
set -u
DB_URL=${DB_URL:-postgresql://postgres:postgres@127.0.0.1:54322/postgres}
case $DB_URL in *@127.0.0.1:*|*@localhost:*) ;; *)
  [ "${PROBES_ALLOW_REMOTE:-}" = 1 ] || { echo "FAIL refusing to write to a non-local database ($DB_URL)"; exit 1; } ;;
esac
N=12
POSTER=a77ac000-0000-4000-8000-000000000100
CH=a77ac000-0000-4000-8000-0000000001cc
racer() { printf 'a77ac000-0000-4000-8000-0000000001%02d' "$1"; }
q() { psql "$DB_URL" -X -q -v ON_ERROR_STOP=1 -Atc "$1"; }

cleanup() {
  q "delete from public.challenges where id = '$CH';
     delete from public.profiles where id::text like 'a77ac000-0000-4000-8000-0000000001%';
     delete from auth.users where id::text like 'a77ac000-0000-4000-8000-0000000001%';" >/dev/null 2>&1
}
cleanup

users="('$POSTER', 'race-poster@probe.invalid', 'authenticated', 'authenticated')"
profs="('$POSTER', 'Race Poster', 'tennis', '1990-01-01', 3.5)"
for i in $(seq 1 $N); do
  users+=", ('$(racer "$i")', 'race-$i@probe.invalid', 'authenticated', 'authenticated')"
  profs+=", ('$(racer "$i")', 'Racer $i', 'tennis', '1990-01-01', 3.5)"
done
q "insert into auth.users (id, email, aud, role) values $users;
   insert into public.profiles (id, display_name, sport, date_of_birth, ntrp) values $profs;
   insert into public.challenges (id, from_user, sport, status, challenge_type)
   values ('$CH', '$POSTER', 'tennis', 'pending', 'open');" || { echo "FAIL setup"; cleanup; exit 1; }

OUT=$(mktemp -d)
# A starting gate: the racers queue on an advisory lock this session holds,
# so all 12 calls are released together instead of one after another.
GATE=73217
psql "$DB_URL" -X -q -Atc "select pg_advisory_lock($GATE); select pg_sleep(2);" >/dev/null &
GATE_PID=$!
sleep 0.5
for i in $(seq 1 $N); do
  u=$(racer "$i")
  ( psql "$DB_URL" -X -q -v ON_ERROR_STOP=1 -Atc "
      select pg_advisory_lock_shared($GATE); select pg_advisory_unlock_shared($GATE);
      begin;
      select set_config('request.jwt.claims', '{\"sub\":\"$u\",\"role\":\"authenticated\"}', true);
      set local role authenticated;
      select public.accept_open_challenge('$CH', '$u');
      commit;" >/dev/null 2>"$OUT/$i.err" && touch "$OUT/$i.ok" ) &
done
wait "$GATE_PID"
wait

ok=$(ls "$OUT" | grep -c '\.ok$')
winner=$(q "select to_user from public.challenges where id = '$CH'")
status=$(q "select status from public.challenges where id = '$CH'")
won_file=""
for i in $(seq 1 $N); do [ -f "$OUT/$i.ok" ] && won_file=$(racer "$i"); done
other_errors=$(cat "$OUT"/*.err 2>/dev/null | grep 'ERROR' | grep -vc 'already accepted' || true)

[ "$ok" = 1 ] && echo "PASS exactly one accept succeeded" || echo "FAIL $ok accepts succeeded (expected 1)"
[ "$status" = accepted ] && echo "PASS challenge is accepted" || echo "FAIL challenge status is '$status'"
[ -n "$won_file" ] && [ "$winner" = "$won_file" ] && echo "PASS the opponent is the one who succeeded" \
  || echo "FAIL opponent '$winner', successful racer '$won_file'"
[ "$other_errors" = 0 ] && echo "PASS the other $((N-1)) were told it's taken" \
  || { echo "FAIL $other_errors unexpected errors:"; cat "$OUT"/*.err | grep 'ERROR' | grep -v 'already accepted' | head -3; }

rm -rf "$OUT"
cleanup
