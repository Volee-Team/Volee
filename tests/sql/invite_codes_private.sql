-- runs-in: ci
-- invite_codes_private.sql
--
-- Rule (HANDOFF.md open item; invite_claim's own audit note): an invite code
-- is a private link. Using someone's code makes you their accepted friend,
-- which unlocks DMs, so only its owner (who chooses to share it) may see it.
-- Other players must not be able to read it from profiles or anywhere else.
-- The feature itself keeps working: every player has a code, sees their own
-- through invite_status / invite_record, and a new account can claim it.
--
-- A is an established adult. B is a brand-new adult account in A's bracket.
-- Rolled back.
--
-- Expected: every row reads PASS.

begin;

create temporary table _r (check_name text, expected text, actual text) on commit drop;
grant all on _r to authenticated;

do $$
declare
  A constant uuid := 'a77ac000-0000-4000-8000-0000000000c1';
  B constant uuid := 'a77ac000-0000-4000-8000-0000000000c2';
  a_code text;
  seen text;
  n int;
begin
  insert into auth.users (id, email, aud, role, created_at)
  values (A, 'inv-a@probe.invalid', 'authenticated', 'authenticated', now() - interval '60 days'),
         (B, 'inv-b@probe.invalid', 'authenticated', 'authenticated', now());
  insert into public.profiles (id, display_name, sport, date_of_birth, ntrp, tier, rating)
  values (A, 'Inv A', 'tennis', '1990-01-01', 3.5, null, 350),
         (B, 'Inv B', 'tennis', '1991-01-01', 3.5, null, 350);

  -- A sees their own code.
  perform set_config('request.jwt.claims', json_build_object('sub', A, 'role', 'authenticated')::text, true);
  perform set_config('role', 'authenticated', true);
  a_code := public.invite_status() ->> 'code';
  insert into _r values ('a player has a code and sees it', 'true', (a_code ~ '^[A-Z0-9]{6}$')::text);
  insert into _r values ('invite_record returns the same code', a_code, public.invite_record('[]'::jsonb) ->> 'code');

  -- B tries to read it.
  perform set_config('request.jwt.claims', json_build_object('sub', B, 'role', 'authenticated')::text, true);
  begin
    execute format('select invite_code from public.profiles where id = %L', A) into seen;
  exception when others then seen := null; end;
  insert into _r values ('another player cannot read the code from profiles', 'hidden', coalesce(seen, 'hidden'));
  begin
    execute format('select row_to_json(p)::text from public.profiles p where id = %L', A) into seen;
  exception when others then seen := null; end;
  insert into _r values ('a whole-row profile read does not carry it', 'false',
    (coalesce(seen, '') like '%' || a_code || '%')::text);
  begin
    execute 'select count(*) from public.invite_codes' into n;
  exception when others then n := 0; end;
  insert into _r values ('no codes readable from a codes table', '0', n::text);

  -- The feature still works: B claims A's code and they become friends.
  perform public.invite_claim(a_code);
  perform set_config('role', 'postgres', true);
  select count(*) into n from public.friendships
   where status = 'accepted' and ((user_id = A and friend_id = B) or (user_id = B and friend_id = A));
  insert into _r values ('a new account can still claim a shared code', '1', n::text);
end $$;

select case when expected = actual then 'PASS' else 'FAIL' end as result, check_name, expected, actual
from _r order by check_name;

rollback;
