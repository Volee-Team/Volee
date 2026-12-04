-- Probe for 2026_10_24_admin_full_control.sql. Push disabled in the transaction; everything rolls back.
begin;
alter table public.doubles_notifications disable trigger doubles_push_dispatch_trg;
create temp table _r(step text, ok boolean, detail text);
do $$
declare
  adm uuid := 'b064084f-8abd-484f-bef8-a0953e1e7313';
  theo uuid := (select id from auth.users where email='theo.vance@volee.test');
  sam  uuid := (select id from auth.users where email='sam.ellis@volee.test');
  sid uuid; dsid uuid; n int; jx jsonb; mem uuid; c uuid; m uuid;
begin
  perform set_config('request.jwt.claims', json_build_object('sub', sam, 'role','authenticated')::text, true);
  begin perform admin_activity(); insert into _r values ('player refused', false, 'allowed');
  exception when others then insert into _r values ('player refused', true, sqlerrm); end;
  perform set_config('request.jwt.claims', json_build_object('sub', adm, 'role','authenticated')::text, true);

  -- singles seasons
  insert into _r values ('3 seeded seasons', jsonb_array_length(admin_singles_seasons()) = 3, admin_singles_seasons()::text);
  insert into _r values ('season start unchanged (Jul 1)', singles_season_start(current_date) = '2026-07-01', singles_season_start(current_date)::text);
  insert into _r values ('current season = 2', (current_singles_season()->>'number')::int = 2, current_singles_season()::text);
  begin perform admin_save_singles_season(null, 'Overlap', '2026-10-01', '2026-12-01'); insert into _r values ('overlap refused', false, 'allowed');
  exception when others then insert into _r values ('overlap refused', true, sqlerrm); end;
  sid := admin_save_singles_season(null, 'Season 4', '2027-03-01', '2027-07-01');
  insert into _r values ('new season saved', sid is not null, null);
  perform admin_delete_singles_season(sid);
  insert into _r values ('future season deleted', not exists(select 1 from singles_seasons where id=sid), null);
  -- move Season 3 start earlier -> season start changes
  update singles_seasons set starts_on='2026-10-20' where name='Season 3';
  update singles_seasons set ends_on='2026-10-20' where name='Season 2';
  insert into _r values ('season start follows table', singles_season_start(current_date) = '2026-10-20', singles_season_start(current_date)::text);
  update singles_seasons set starts_on='2026-11-01' where name='Season 3';
  update singles_seasons set ends_on='2026-11-01' where name='Season 2';

  -- players
  perform admin_update_player(theo, '{"display_name":"Theo V","no_show_count":2}');
  insert into _r values ('player edited', (select display_name from profiles where id=theo)='Theo V', null);
  begin perform admin_update_player(theo, '{"email":"x"}'); insert into _r values ('bad field refused', false, 'allowed');
  exception when others then insert into _r values ('bad field refused', true, sqlerrm); end;
  perform admin_suspend_player(theo, 'test');
  insert into _r values ('suspended: banned + hidden', (select banned_until is not null from auth.users where id=theo) and (select is_hidden from profiles where id=theo), null);
  perform admin_unsuspend_player(theo);
  insert into _r values ('unsuspended', (select banned_until is null from auth.users where id=theo) and not (select coalesce(is_hidden,false) from profiles where id=theo), null);
  perform admin_set_admin(theo, true);
  insert into _r values ('admin granted', exists(select 1 from app_admins where user_id=theo), null);
  perform admin_set_admin(theo, false);
  begin perform admin_set_admin(adm, false); insert into _r values ('cant revoke self', false, 'allowed');
  exception when others then insert into _r values ('cant revoke self', true, sqlerrm); end;

  -- matches
  insert into _r values ('singles matches list', jsonb_typeof(admin_singles_matches())='array', jsonb_array_length(admin_singles_matches())::text);
  insert into _r values ('challenges list', jsonb_typeof(admin_singles_challenges())='array', jsonb_array_length(admin_singles_challenges())::text);
  select id into m from matches order by created_at desc limit 1;
  perform admin_void_match(m, 'test');
  insert into _r values ('match voided', (select status from matches where id=m)='void', null);
  insert into _r values ('doubles matches list', jsonb_typeof(admin_doubles_matches())='array', jsonb_array_length(admin_doubles_matches())::text);

  -- doubles
  update doubles_seasons set registration_opens_on='2025-01-01', registration_closes_on='2025-01-31', late_registration_ends_on='2025-02-07', starts_on='2025-01-31', ends_on='2025-05-31', state='archived' where not lifecycle_managed;
  dsid := admin_create_doubles_season('Spring 2027','adult','2027-02-01','2027-03-01','2027-03-08','2027-03-01','2027-07-01',array['Charlotte'], true);
  insert into _r values ('doubles season created', (select count(*) from doubles_ladders where season_id=dsid)=2, (select state from doubles_seasons where id=dsid));
  perform admin_add_ladder(dsid, 'Decorah');
  insert into _r values ('ladder added', (select count(*) from doubles_ladders where season_id=dsid)=4, null);
  jx := (admin_doubles_teams((select l.season_id from doubles_ladders l join doubles_teams tt on tt.ladder_id=l.id limit 1)))->0;
  mem := ((jx->'roster')->0->>'member_id')::uuid;
  perform admin_remove_team_member(mem);
  insert into _r values ('member removed despite lock', not exists(select 1 from doubles_team_members where id=mem), jx->>'name');
  insert into _r values ('flex list', jsonb_typeof(admin_flex_requests())='array', null);

  -- announcements
  n := admin_announce('everyone', null, null, 'Hi', 'Test', false);
  insert into _r values ('preview count, nothing sent', n > 100 and not exists(select 1 from doubles_notifications where kind='announcement'), n::text);
  n := admin_announce('player', null, sam, 'Hi Sam', 'Test message', true);
  insert into _r values ('one-player announcement', n = 1 and exists(select 1 from doubles_notifications where kind='announcement' and recipient_id=sam), null);
  insert into _r values ('audit log has entries', jsonb_array_length(admin_activity()) >= 10, jsonb_array_length(admin_activity())::text);
end $$;
select * from _r;
rollback;
