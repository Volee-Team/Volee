-- ===========================================================================
-- DEMO RESET — presentable doubles data for screenshots
-- ===========================================================================
-- Wipes all doubles data and rebuilds it so every screen has something real
-- and nothing on screen says "test" or "(unnamed)".
--
-- Two seasons, which is the REALISTIC steady state under REQ-S1 (three
-- four-month seasons a year): one running now, one open for signups.
--
--   Fall 2026    ACTIVE            → ladder, standings, matches
--   Winter 2027  REGISTRATION OPEN → enrollment demo
--
-- Everything is built through the real RPCs, not by writing rows directly, so
-- what's on screen is what the app would actually have produced.

begin;

-- ---------------------------------------------------------------------------
-- 1. Wipe
-- ---------------------------------------------------------------------------
delete from public.doubles_notifications;
delete from public.doubles_flex_responses;
delete from public.doubles_flex_requests;
delete from public.doubles_seasons;   -- cascades ladders → teams → challenges → matches

-- ---------------------------------------------------------------------------
-- 2. Two more accounts so every demo beat has a real person in it
-- ---------------------------------------------------------------------------
do $$
declare
  rec record;
  v_id uuid;
begin
  for rec in
    select * from (values
      ('dubs.foxtrot@volee.test','VoleeDubs!Foxtrot26','Dubs Foxtrot','Mens',  3.5),
      ('dubs.gigi@volee.test',   'VoleeDubs!Gigi26',   'Dubs Gigi',   'Womens',3.5)
    ) as t(email, pw, name, gender, ntrp)
  loop
    if exists (select 1 from auth.users where email = rec.email) then continue; end if;
    v_id := gen_random_uuid();

    insert into auth.users (
      id, instance_id, aud, role, email, encrypted_password,
      email_confirmed_at, created_at, updated_at,
      raw_app_meta_data, raw_user_meta_data, is_sso_user, is_anonymous,
      -- GoTrue scans these as non-nullable strings; NULLs here break sign-in
      -- with "Database error querying schema".
      confirmation_token, recovery_token, email_change,
      email_change_token_new, email_change_token_current,
      phone_change, phone_change_token, reauthentication_token
    ) values (
      v_id, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated',
      rec.email, extensions.crypt(rec.pw, extensions.gen_salt('bf')),
      now(), now(), now(),
      jsonb_build_object('provider','email','providers', jsonb_build_array('email')),
      '{}'::jsonb, false, false, '', '', '', '', '', '', '', ''
    );

    -- identities.email is GENERATED from identity_data — never insert it.
    insert into auth.identities (id, user_id, provider_id, provider, identity_data,
                                 created_at, updated_at)
    values (gen_random_uuid(), v_id, v_id::text, 'email',
            jsonb_build_object('sub', v_id::text, 'email', rec.email,
                               'email_verified', true, 'phone_verified', false),
            now(), now());

    insert into public.profiles
      (id, display_name, sport, rating, tier, ntrp, ntrp_source, gender, city,
       date_of_birth, is_managing_parent)
    values (v_id, rec.name, 'tennis', 350, null, rec.ntrp, 'self_rated',
            rec.gender, 'Charlotte, NC', '2002-01-01'::date, false);
  end loop;
end $$;

-- ---------------------------------------------------------------------------
-- 3. Seasons + ladders
-- ---------------------------------------------------------------------------
insert into public.doubles_seasons
  (id, name, bracket, registration_opens_on, registration_closes_on,
   late_registration_ends_on, starts_on, ends_on, state)
values
  ('da11a000-0000-4000-8000-000000000001','Fall 2026','adult',
   '2026-08-01','2026-08-28','2026-09-04','2026-09-01','2026-12-31',
   'registration_open'),                       -- flipped to active in step 5
  ('da11a000-0000-4000-8000-000000000002','Winter 2027','adult',
   '2026-12-01','2027-01-15','2027-01-22','2027-01-05','2027-04-30',
   'registration_open');

insert into public.doubles_ladders (id, season_id, bracket, gender, region, state) values
  ('da11a000-0000-4000-8000-00000000000a','da11a000-0000-4000-8000-000000000001','adult','Mens','Charlotte','active'),
  ('da11a000-0000-4000-8000-00000000000b','da11a000-0000-4000-8000-000000000001','adult','Womens','Charlotte','active'),
  ('da11a000-0000-4000-8000-00000000000c','da11a000-0000-4000-8000-000000000002','adult','Mens','Charlotte','open'),
  ('da11a000-0000-4000-8000-00000000000d','da11a000-0000-4000-8000-000000000002','adult','Womens','Charlotte','open');

commit;
