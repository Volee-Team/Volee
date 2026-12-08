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
# Local only: these probes write (rolled back, or throwaway rows) and lock
# tables. Production is never a target.
case $DB_URL in *@127.0.0.1:*|*@localhost:*) ;; *)
  [ "${PROBES_ALLOW_REMOTE:-}" = 1 ] || { echo "Refusing a non-local database: $DB_URL"; exit 2; } ;;
esac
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

mutate "DMs open to anyone signed in (no match/friend/bracket gate)" attack_privilege_lines.sql \
  "no DM to a stranger without a match or friendship" \
  "drop policy messages_insert_not_blocked on public.messages;
   create policy probe_mutation on public.messages for insert to authenticated with check (from_user = auth.uid());"

mutate "signed out may create profiles" attack_privilege_lines.sql \
  "signed out created no profile" \
  "grant insert on public.profiles to anon;
   create policy probe_mutation on public.profiles for insert to anon with check (true);"

mutate "a view that skips row level security, readable when signed in" grants_signed_out_and_signed_in.sql \
  "every view a client role can read runs as the caller" \
  "create view public.probe_mutation_v as select id from public.profiles;
   grant select on public.probe_mutation_v to authenticated;"

mutate "get_email_for_username opened to signed-out callers" grants_signed_out_and_signed_in.sql \
  "get_email_for_username: no client role can run it" \
  "grant execute on function public.get_email_for_username(citext) to anon;"

mutate "a migration grants a new function to PUBLIC" grants_signed_out_and_signed_in.sql \
  "anon executes only the allowed functions" \
  "create function public.probe_mutation_fn() returns int language sql as 'select 1';
   grant execute on function public.probe_mutation_fn() to public;"

mutate "a table left with an anon grant" grants_signed_out_and_signed_in.sql \
  "anon has no table or view privilege" \
  "grant select on public.profiles to anon;"

mutate "signed-in players may truncate a table" grants_signed_out_and_signed_in.sql \
  "no client role can TRUNCATE (skips row level security)" \
  "grant truncate on public.profiles to authenticated;"

mutate "new tables give signed-in players TRUNCATE again" new_objects_start_closed.sql \
  "a new table gives signed-in players no TRUNCATE" \
  "alter default privileges for role postgres in schema public grant truncate on tables to authenticated;"

mutate "invite codes readable by other players" invite_codes_private.sql \
  "no codes readable from a codes table" \
  "grant select on public.invite_codes to authenticated;
   create policy probe_mutation on public.invite_codes for select to authenticated using (true);"

mutate "invite code back on profiles" invite_codes_private.sql \
  "a whole-row profile read does not carry it" \
  "alter table public.profiles add column probe_code text;
   create or replace function public.probe_copy_code() returns trigger language plpgsql security definer set search_path = public as
     'begin update public.profiles set probe_code = new.code where id = new.user_id; return null; end';
   create trigger probe_copy_code after insert on public.invite_codes for each row execute function public.probe_copy_code();"

mutate "the PUBLIC execute default restored" new_objects_start_closed.sql \
  "a new function is not executable signed out" \
  "alter default privileges for role postgres grant execute on functions to public;"

mutate "row level security switched off on push_tokens" grants_signed_out_and_signed_in.sql \
  "every table a client role can touch has row level security" \
  "alter table public.push_tokens disable row level security;"

[ "$FAILED" -eq 0 ] && echo "Every mutation turned its probe red." || echo "Some probes stayed green with their rule broken."
exit $FAILED
