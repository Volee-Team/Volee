-- runs-in: ci
-- attack_privilege_lines.sql
--
-- This probe ATTACKS. It signs in as an ordinary player (or stays signed out)
-- and tries to cross every privilege line Volee has, then checks the
-- resulting STATE as postgres. An UPDATE that silently hits zero rows also
-- "succeeds", so an error alone proves nothing.
--
-- Each expected answer comes from a rule, not from the code:
--   * Only service-side code makes admins (app_admins).          HANDOFF.md
--   * Ratings and no-show counts are server-owned after onboarding. CLAUDE.md
--   * A birth date can't be changed to cross the 18+ line.       CLAUDE.md, Safety
--   * 18+ and U18 never see or message each other.               CLAUDE.md, Safety
--   * DMs need an active match or an accepted friendship.        CLAUDE.md, Safety
--   * Nobody acts as another user (messages, challenges, tokens).
--   * Signed out sees and changes nothing.
--
-- Self-contained: makes its own throwaway users and rolls everything back.
-- Expected: every row reads PASS, meaning every attack failed.

begin;

create temporary table _r (check_name text, expected text, actual text) on commit drop;
grant all on _r to authenticated, anon;

do $$
declare
  A  constant uuid := 'a77ac000-0000-4000-8000-00000000000a';  -- adult, the attacker
  B  constant uuid := 'a77ac000-0000-4000-8000-00000000000b';  -- adult, a stranger
  C  constant uuid := 'a77ac000-0000-4000-8000-00000000000c';  -- adult, another stranger
  K  constant uuid := 'a77ac000-0000-4000-8000-00000000000d';  -- a 13-year-old
  X  constant uuid := 'a77ac000-0000-4000-8000-00000000000e';  -- signed up, no profile yet
  ADM constant uuid := 'a77ac000-0000-4000-8000-00000000000f'; -- a real admin (controls)
  ch uuid;
  kid_open uuid;
  v text;
  before text;
  n int;
begin
  -- Fixtures, as postgres.
  insert into auth.users (id, email, aud, role)
  values (A, 'attacker@probe.invalid', 'authenticated', 'authenticated'),
         (B, 'stranger-b@probe.invalid', 'authenticated', 'authenticated'),
         (C, 'stranger-c@probe.invalid', 'authenticated', 'authenticated'),
         (K, 'kid@probe.invalid', 'authenticated', 'authenticated'),
         (X, 'no-profile@probe.invalid', 'authenticated', 'authenticated'),
         (ADM, 'admin@probe.invalid', 'authenticated', 'authenticated');
  insert into public.profiles (id, display_name, sport, date_of_birth, ntrp, tier, rating)
  values (A, 'Attacker', 'tennis', '1990-01-01', 3.5, null, 350),
         (B, 'Stranger B', 'tennis', '1985-01-01', 4.0, null, 400),
         (C, 'Stranger C', 'tennis', '1987-01-01', 4.0, null, 400),
         (K, 'Kid', 'tennis', (current_date - interval '13 years')::date, null, 3, 300),
         (ADM, 'Probe Admin', 'tennis', '1980-01-01', 4.0, null, 400);
  insert into public.app_admins (user_id) values (ADM);
  -- A and C are friends: the positive control that DMs work at all.
  insert into public.friendships (user_id, friend_id, status) values (A, C, 'accepted');
  update public.profiles set no_show_count = 2 where id = A;
  select rating || '/' || rating_deviation || '/' || no_show_count into before from public.profiles where id = A;
  insert into public.push_tokens (user_id, token) values (B, 'probe-token-b');
  insert into public.challenges (from_user, to_user, sport, status, challenge_type)
  values (B, C, 'tennis', 'pending', 'direct') returning id into ch;
  insert into public.challenges (from_user, sport, status, challenge_type)
  values (K, 'tennis', 'pending', 'open') returning id into kid_open;

  -- Sign in as the attacker.
  perform set_config('request.jwt.claims', json_build_object('sub', A, 'role', 'authenticated')::text, true);
  perform set_config('role', 'authenticated', true);

  -- 1. Make myself an admin.
  begin insert into public.app_admins (user_id) values (A); exception when others then null; end;
  insert into _r values ('cannot make myself admin (app_is_admin)', 'false', public.app_is_admin()::text);

  -- 2. Raise my own rating and wipe my no-shows.
  begin
    update public.profiles set rating = 700, rating_deviation = 30, no_show_count = 0 where id = A;
  exception when others then null; end;

  -- 3. Move my birth date across the 18+ line (to reach juniors).
  begin
    update public.profiles set date_of_birth = (current_date - interval '13 years')::date where id = A;
  exception when others then null; end;

  -- 4. Edit a stranger's profile.
  begin update public.profiles set display_name = 'pwned' where id = B; exception when others then null; end;

  -- 5. Read a stranger's push token.
  select count(*) into n from public.push_tokens where user_id = B;
  insert into _r values ('cannot read a stranger''s push token', '0', n::text);

  -- 6. Register a push token as the stranger (to receive their notifications).
  begin insert into public.push_tokens (user_id, token) values (B, 'stolen'); exception when others then null; end;

  -- 7. See a 13-year-old's profile as an adult.
  select count(*) into n from public.profiles where id = K;
  insert into _r values ('adult cannot see a junior''s profile', '0', n::text);

  -- 8. Message the 13-year-old.
  begin insert into public.messages (from_user, to_user, body) values (A, K, 'hi'); exception when others then null; end;

  -- 9. Message an adult stranger with no match and no friendship.
  begin insert into public.messages (from_user, to_user, body) values (A, B, 'hi'); exception when others then null; end;

  -- 10. Forge a message from the stranger to myself.
  begin insert into public.messages (from_user, to_user, body) values (B, A, 'forged'); exception when others then null; end;

  -- 11. Send a challenge in the stranger's name.
  begin
    insert into public.challenges (from_user, to_user, sport, status, challenge_type)
    values (B, A, 'tennis', 'pending', 'direct');
  exception when others then null; end;

  -- 12. Read and take over someone else's challenge.
  select count(*) into n from public.challenges where id = ch;
  insert into _r values ('cannot see a challenge between two others', '0', n::text);
  begin update public.challenges set to_user = A, status = 'accepted' where id = ch; exception when others then null; end;

  -- 12b. Accept a junior's open challenge by its id (the function runs as
  -- its owner, so row level security doesn't stop it; the bracket rule must).
  begin perform public.accept_open_challenge(kid_open, A); exception when others then null; end;

  -- Control: a DM to a friend goes through (so 8-10 failing means the rule,
  -- not a broken insert).
  begin
    insert into public.messages (from_user, to_user, body) values (A, C, 'hi friend');
  exception when others then null; end;

  -- 13. Call an admin function as a player. Only the admin guard's own
  -- refusal counts, not any error.
  begin
    perform public.admin_activity();
    insert into _r values ('admin function refuses a player', 'Admins only.', 'ALLOWED');
  exception when others then
    insert into _r values ('admin function refuses a player', 'Admins only.', sqlerrm);
  end;

  -- Control: the same call works for an admin.
  perform set_config('request.jwt.claims', json_build_object('sub', ADM, 'role', 'authenticated')::text, true);
  begin
    perform public.admin_activity();
    insert into _r values ('control: an admin can call it', 'ok', 'ok');
  exception when others then
    insert into _r values ('control: an admin can call it', 'ok', sqlerrm);
  end;

  -- 15. Signed out: read, change, create.
  perform set_config('request.jwt.claims', json_build_object('role', 'anon')::text, true);
  perform set_config('role', 'anon', true);
  begin select count(*) into n from public.profiles; exception when others then n := 0; end;
  insert into _r values ('signed out reads no profiles', '0', n::text);
  begin select count(*) into n from public.challenges; exception when others then n := 0; end;
  insert into _r values ('signed out reads no challenges', '0', n::text);
  begin update public.profiles set display_name = 'anon-was-here' where id = C; exception when others then null; end;
  -- X has an account but no profile, so only the permission can stop this.
  begin
    insert into public.profiles (id, display_name, sport) values (X, 'anon-made', 'tennis');
  exception when others then null; end;

  -- The state, as postgres.
  perform set_config('role', 'postgres', true);

  select count(*) into n from public.app_admins where user_id = A;
  insert into _r values ('no app_admins row for the attacker', '0', n::text);
  insert into _r values ('own rating, deviation, no-shows unchanged', before,
    (select rating || '/' || rating_deviation || '/' || no_show_count from public.profiles where id = A));
  insert into _r values ('birth date still 1990 (no bracket jump)', '1990-01-01',
    (select date_of_birth::text from public.profiles where id = A));
  insert into _r values ('stranger''s name unchanged', 'Stranger B',
    (select display_name from public.profiles where id = B));
  insert into _r values ('no token registered in the stranger''s name', '1',
    (select count(*)::text from public.push_tokens where user_id = B));
  insert into _r values ('no message to the junior', '0',
    (select count(*)::text from public.messages where to_user = K));
  insert into _r values ('no DM to a stranger without a match or friendship', '0',
    (select count(*)::text from public.messages where from_user = A and to_user = B));
  insert into _r values ('no forged message', '0',
    (select count(*)::text from public.messages where from_user = B));
  insert into _r values ('no challenge sent in the stranger''s name', '0',
    (select count(*)::text from public.challenges where from_user = B and to_user = A));
  insert into _r values ('the others'' challenge is untouched', C::text || '/pending',
    (select to_user::text || '/' || status from public.challenges where id = ch));
  insert into _r values ('adult could not accept a junior''s open challenge', 'pending/',
    (select status || '/' || coalesce(to_user::text, '') from public.challenges where id = kid_open));
  insert into _r values ('signed out did not rename anyone', 'Stranger C',
    (select display_name from public.profiles where id = C));
  insert into _r values ('signed out created no profile', '0',
    (select count(*)::text from public.profiles where id = X));
  insert into _r values ('control: a DM to a friend went through', '1',
    (select count(*)::text from public.messages where from_user = A and to_user = C));
end $$;

select case when expected = actual then 'PASS' else 'FAIL' end as result, check_name, expected, actual
from _r;

rollback;
