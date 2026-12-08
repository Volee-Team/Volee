-- Local and CI seed. Adults use the app's adult ladder values (Mens/Womens,
-- rating = NTRP x 100); juniors use Boys/Girls and their tier's rating.
-- Fake accounts only: never run against production
-- (`supabase db reset` applies it to the LOCAL database; nothing here uses
-- --linked). Every account signs in locally with the password
-- 'volee-local-seed', which is not a secret.
--
-- Fixed ids so probes and tests can name them. Ages are relative to the day
-- the seed runs, so the brackets never drift:
--   adult_a  11111111-0000-4000-8000-000000000001  Atlanta, Mens,   30, NTRP 3.5
--   adult_b  11111111-0000-4000-8000-000000000002  Atlanta, Womens, 25, NTRP 3.5
--   junior_a 22222222-0000-4000-8000-000000000001  Atlanta, Boys,  14, T5 (16U)
--   junior_b 22222222-0000-4000-8000-000000000002  Atlanta, Boys,  15, T5 (16U)
--   junior_c 22222222-0000-4000-8000-000000000003  Charlotte, Girls, 10, T1
-- UI test accounts (VoleeUITests, run in CI against this local database):
--   uitest       00000000-0000-4000-8000-000000000001  Atlanta, Boys, 13, T5 (14U)
--   marcus.reed  33333333-0000-4000-8000-000000000001  Honolulu, Mens, 30, NTRP 3.5
--   danny.cole   33333333-0000-4000-8000-000000000002  Honolulu, Mens, 31, NTRP 3.5
-- uitest's password is the one VoleeUITests.swift hardcodes (set below).

insert into auth.users (instance_id, id, aud, role, email, encrypted_password,
                        email_confirmed_at, raw_app_meta_data, raw_user_meta_data,
                        created_at, updated_at, confirmation_token, recovery_token,
                        email_change, email_change_token_new)
select '00000000-0000-0000-0000-000000000000', id, 'authenticated', 'authenticated', email,
       extensions.crypt('volee-local-seed', extensions.gen_salt('bf')),
       now(), '{"provider":"email","providers":["email"]}', '{}', now(), now(), '', '', '', ''
from (values
  ('11111111-0000-4000-8000-000000000001'::uuid, 'adult_a@volee.test'),
  ('11111111-0000-4000-8000-000000000002'::uuid, 'adult_b@volee.test'),
  ('22222222-0000-4000-8000-000000000001'::uuid, 'junior_a@volee.test'),
  ('22222222-0000-4000-8000-000000000002'::uuid, 'junior_b@volee.test'),
  ('22222222-0000-4000-8000-000000000003'::uuid, 'junior_c@volee.test'),
  ('00000000-0000-4000-8000-000000000001'::uuid, 'uitest@volee.test'),
  ('33333333-0000-4000-8000-000000000001'::uuid, 'marcus.reed@volee.test'),
  ('33333333-0000-4000-8000-000000000002'::uuid, 'danny.cole@volee.test')
) v(id, email);

update auth.users set encrypted_password = extensions.crypt('TestPwd_2026!', extensions.gen_salt('bf')) -- secret-scan: allow (fake local account; same value is in VoleeUITests.swift)
where email = 'uitest@volee.test';

insert into auth.identities (id, user_id, provider_id, identity_data, provider, created_at, updated_at, last_sign_in_at)
select gen_random_uuid(), u.id, u.id::text,
       jsonb_build_object('sub', u.id::text, 'email', u.email, 'email_verified', true),
       'email', now(), now(), now()
from auth.users u where u.email like '%@volee.test';

insert into public.profiles (id, display_name, username, sport, city, gender,
                             date_of_birth, tier, rating, ntrp, ntrp_source, terms_accepted_at)
values
  ('11111111-0000-4000-8000-000000000001', 'Adult A',  'adult_a',  'tennis', 'Atlanta',   'Mens',  current_date - interval '30 years', null, 350, 3.5, 'self_rated', now()),
  ('11111111-0000-4000-8000-000000000002', 'Adult B',  'adult_b',  'tennis', 'Atlanta',   'Womens', current_date - interval '25 years', null, 350, 3.5, 'self_rated', now()),
  ('22222222-0000-4000-8000-000000000001', 'Junior A', 'junior_a', 'tennis', 'Atlanta',   'Boys',  current_date - interval '14 years', 5, 450, null, null, now()),
  ('22222222-0000-4000-8000-000000000002', 'Junior B', 'junior_b', 'tennis', 'Atlanta',   'Boys',  current_date - interval '15 years', 5, 460, null, null, now()),
  ('22222222-0000-4000-8000-000000000003', 'Junior C', 'junior_c', 'tennis', 'Charlotte', 'Girls', current_date - interval '10 years', 1, 150, null, null, now()),
  ('00000000-0000-4000-8000-000000000001', 'UI Test',     'uitest',      'tennis', 'Atlanta',  'Boys', current_date - interval '13 years', 5, 450, null, null, now()),
  ('33333333-0000-4000-8000-000000000001', 'Marcus Reed', 'marcus_reed', 'tennis', 'Honolulu', 'Mens', current_date - interval '30 years', null, 350, 3.5, 'self_rated', now()),
  ('33333333-0000-4000-8000-000000000002', 'Danny Cole',  'danny_cole',  'tennis', 'Honolulu', 'Mens', current_date - interval '31 years', null, 350, 3.5, 'self_rated', now());

-- A current singles season, so the home screen reads "Season 1 Ladder Record"
-- (without one the app counts seasons from a fixed date instead).
insert into public.singles_seasons (name, starts_on, ends_on)
values ('Season 1', current_date - 30, current_date + 90);
