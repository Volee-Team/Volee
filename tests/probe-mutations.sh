#!/usr/bin/env bash
# The probes can fail. Each case breaks one rule inside a transaction, runs
# the probe that guards it in the same session, and expects the named check
# to go red. The transaction is rolled back, so the database is unchanged.
#
#   bash tests/probe-mutations.sh        (after tests/run-probes.sh is green)
#
# A probe that stays green with its rule broken guards nothing.
set -uo pipefail
cd "$(dirname "$0")/.." || exit 2
DB_URL=${DB_URL:-postgresql://postgres:postgres@127.0.0.1:54322/postgres}
FAILED=0

mutate() {  # NAME PROBE EXPECTED_FAILING_CHECK SQL
  local name=$1 probe=$2 check=$3 sql=$4 out
  out=$( { echo "begin;"; echo "$sql"; cat "tests/sql/$probe"; echo "rollback;"; } \
         | psql "$DB_URL" -X -f - 2>&1 )
  if grep -E 'FAIL' <<<"$out" | grep -qF "$check"; then
    echo "  ok    $name -> red on '$check'"
  else
    echo "  FAIL  $name: '$check' did not go red"; grep -E 'FAIL|ERROR' <<<"$out" | head -3 | sed 's/^/          /'
    FAILED=1
  fi
}

mutate "players may edit their own rating" attack_privilege_lines.sql \
  "own rating, deviation, no-shows unchanged" \
  "drop trigger profiles_protect_client_fields_trg on public.profiles;"

mutate "players may add themselves to app_admins" attack_privilege_lines.sql \
  "cannot make myself admin" \
  "grant insert on public.app_admins to authenticated;
   create policy probe_mutation on public.app_admins for insert to authenticated with check (true);"

mutate "adults may read every profile" attack_privilege_lines.sql \
  "adult cannot see a junior's profile" \
  "create policy probe_mutation on public.profiles for select to authenticated using (true);"

mutate "push tokens readable by anyone signed in" attack_privilege_lines.sql \
  "cannot read a stranger's push token" \
  "create policy probe_mutation on public.push_tokens for select to authenticated using (true);"

mutate "get_email_for_username opened to signed-out callers" grants_signed_out_and_signed_in.sql \
  "get_email_for_username: no client role can run it" \
  "grant execute on function public.get_email_for_username(citext) to anon;"

mutate "a new function left with Postgres's default PUBLIC execute" grants_signed_out_and_signed_in.sql \
  "anon executes only username_available" \
  "create function public.probe_mutation_fn() returns int language sql as 'select 1';"

mutate "row level security switched off on push_tokens" grants_signed_out_and_signed_in.sql \
  "every table a client role can touch has row level security" \
  "alter table public.push_tokens disable row level security;"

[ "$FAILED" -eq 0 ] && echo "Every mutation turned its probe red." || echo "Some probes stayed green with their rule broken."
exit $FAILED
