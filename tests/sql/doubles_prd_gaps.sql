-- Probe for 2026_09_29_doubles_prd_gaps.sql. Everything rolls back.
begin;
-- The roster lock refuses edits once registration closes; this probe builds
-- its own pending team, so lift the lock inside the (rolled-back) transaction.
alter table public.doubles_team_members disable trigger user;
create temp table _res(step text, ok boolean, detail text);
do $$
declare
  a uuid := (select id from auth.users where email='sam.ellis@volee.test');
  b uuid := (select id from auth.users where email='theo.vance@volee.test');
  c uuid := (select id from auth.users where email='marcus.reed@volee.test');
  lad uuid := (select id from doubles_ladders limit 1);
  t uuid; req doubles_flex_requests; x text; ok boolean; why text;
begin
  -- 1. no direct update policy
  insert into _res values ('invite policy gone', not exists(select 1 from pg_policies where tablename='doubles_team_members' and cmd='UPDATE'), null);

  -- 2. cancel: organiser a, b accepted, c invited
  delete from doubles_team_members where ladder_id=lad and player_id in (a,b,c);
  insert into doubles_teams(ladder_id,name,created_by,state) values (lad,'Probe team',a,'pending') returning id into t;
  insert into doubles_team_members(team_id,ladder_id,player_id,role,skill_system,skill_value,status) values
    (t,lad,a,'primary','ntrp',3.5,'accepted'),(t,lad,b,'primary','ntrp',3.5,'accepted'),(t,lad,c,'alternate','ntrp',3.5,'invited');
  perform set_config('request.jwt.claims', json_build_object('sub',b,'role','authenticated')::text, true);
  x := doubles_cancel_registration(t);
  insert into _res values ('member steps out -> team still pending (c undecided)', x='pending' and (select status from doubles_team_members where team_id=t and player_id=b)='declined', x);
  perform set_config('request.jwt.claims', json_build_object('sub',a,'role','authenticated')::text, true);
  x := doubles_cancel_registration(t);
  insert into _res values ('organiser cancels -> dissolved, slots freed', x='dissolved' and not exists(select 1 from doubles_team_members where team_id=t and status in ('invited','accepted')), x);
  begin perform doubles_cancel_registration(t); insert into _res values ('cancel twice refused', false, 'allowed');
  exception when others then insert into _res values ('cancel twice refused', true, sqlerrm); end;

  -- 3. unrated
  update profiles set ntrp=3.0, ntrp_source='pending' where id=b;
  select eligible, reason into ok, why from doubles_partner_eligible(a,b);
  insert into _res values ('pending partner refused', not ok, why);
  perform set_config('request.jwt.claims', json_build_object('sub',b,'role','authenticated')::text, true);
  perform rate_myself(3.5);
  select eligible, reason into ok, why from doubles_partner_eligible(a,b);
  insert into _res values ('after rate_myself eligible', ok and (select ntrp_source from profiles where id=b)='self_rated', why);
  begin perform rate_myself(4.0); insert into _res values ('rate_myself twice refused', false, 'allowed');
  exception when others then insert into _res values ('rate_myself twice refused', true, sqlerrm); end;
  insert into _res values ('register_team patched', pg_get_functiondef('doubles_register_team(uuid,uuid[],text)'::regprocedure) like '%ntrp_source = ''pending''%', null);

  -- 4. prefs
  select * into req from doubles_flex_requests limit 1;
  req.created_by := a; req.is_mixed := false; req.location_lat := null; req.location_lng := null;
  req.scheduled_for := '2026-10-03 23:00:00+00';  -- Saturday 7pm New York
  insert into _res values ('no prefs row -> alerted', doubles_flex_wants(c, req), null);
  insert into doubles_flex_prefs(player_id, alerts_on) values (c, false);
  insert into _res values ('alerts off -> not alerted', not doubles_flex_wants(c, req), null);
  update doubles_flex_prefs set alerts_on=true, days=array[6], dayparts=array['evening'] where player_id=c;
  insert into _res values ('Sat evening matches pref', doubles_flex_wants(c, req), null);
  update doubles_flex_prefs set dayparts=array['morning'] where player_id=c;
  insert into _res values ('morning-only pref filters evening', not doubles_flex_wants(c, req), null);
  update doubles_flex_prefs set dayparts=null, days=null, match_types=array['Mixed'] where player_id=c;
  insert into _res values ('mixed-only pref filters mens', not doubles_flex_wants(c, req), null);
  update doubles_flex_prefs set match_types=null, levels=array[5.0] where player_id=c;
  insert into _res values ('level pref filters host 3.5', not doubles_flex_wants(c, req), (select ntrp::text from profiles where id=a));
  update doubles_flex_prefs set levels=null, radius_miles=5 where player_id=c;
  req.location_lat := 64.8; req.location_lng := -147.7;  -- Fairbanks
  insert into _res values ('radius filters far court', not doubles_flex_wants(c, req) or not exists(select 1 from player_locations where user_id=c), (select count(*)::text from player_locations where user_id=c));
end $$;
select step, ok, detail from _res;
rollback;
