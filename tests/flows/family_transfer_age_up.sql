-- Simulates "registered as a minor, has since turned 18" for the probe teen
-- and gives them a known password (the real flow uses the reset email).
begin;
set local session_replication_role = replica;
update profiles set date_of_birth = (current_date - interval '18 years 10 days')::date
 where id = (select id from auth.users where email='xferprobe@volee.test');
commit;
update auth.users set encrypted_password = crypt('__VOLEE_TEST_PASSWORD__', gen_salt('bf')) where email='xferprobe@volee.test';
