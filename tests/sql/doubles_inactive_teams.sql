-- Probe for inactive teams. Push disabled in the transaction; everything rolls back.
begin;
alter table public.doubles_notifications disable trigger doubles_push_dispatch_trg;
create temp table _res(step text, ok boolean, detail text);
do $$
declare
  lad uuid; top record; other record; cid uuid; n int;
begin
  select ladder_id into lad from doubles_standings group by ladder_id order by count(*) desc limit 1;
  -- Nobody has played for a month.
  update doubles_challenges set responded_at = now() - interval '30 days', updated_at = now() - interval '30 days' where ladder_id = lad;
  update doubles_matches set played_at = now() - interval '30 days', reported_at = now() - interval '30 days' where ladder_id = lad;
  update doubles_challenges set state='cancelled' where ladder_id = lad and state in ('declined','expired');
  update doubles_teams set confirmed_at = now() - interval '40 days' where ladder_id = lad;

  select * into top from doubles_standings where ladder_id = lad order by position limit 1;
  select * into other from doubles_standings where ladder_id = lad and team_id <> top.team_id order by position limit 1;
  insert into _res values ('unchallenged teams stay active', not exists(select 1 from doubles_standings where ladder_id=lad and inactive), null);

  -- The top team declines a challenge yesterday.
  insert into doubles_challenges(ladder_id, challenger_team_id, challenged_team_id, match_kind, state, created_by, responded_at, created_at, updated_at)
  values (lad, other.team_id, top.team_id, 'competitive', 'declined',
          (select player_id from doubles_team_members where team_id=other.team_id and status='accepted' limit 1),
          now() - interval '1 day', now() - interval '2 days', now() - interval '1 day') returning id into cid;
  insert into _res values ('dodger is inactive', doubles_team_inactive(top.team_id), null);
  insert into _res values ('dodger ranks last', (select position from doubles_standings where team_id=top.team_id) = (select max(position) from doubles_standings where ladder_id=lad), (select string_agg(coalesce(team_name,'?')||' #'||position||case when inactive then ' (inactive)' else '' end, ', ' order by position) from doubles_standings where ladder_id=lad));
  insert into _res values ('record untouched', (select wins from doubles_standings where team_id=top.team_id) = top.wins, null);
  insert into _res values ('challenger stays active', not doubles_team_inactive(other.team_id), null);
  n := doubles_nudge_inactive_teams();
  insert into _res values ('team told once', n = 1 and doubles_nudge_inactive_teams() = 0, (select count(*)::text || ' notifications' from doubles_notifications where kind='team_inactive'));

  -- They accept a challenge: straight back.
  insert into doubles_challenges(ladder_id, challenger_team_id, challenged_team_id, match_kind, state, created_by, responded_at)
  values (lad, other.team_id, top.team_id, 'competitive', 'accepted',
          (select player_id from doubles_team_members where team_id=other.team_id and status='accepted' limit 1), now());
  insert into _res values ('accepting a match reactivates', not doubles_team_inactive(top.team_id) and (select position from doubles_standings where team_id=top.team_id) = 1, null);
end $$;
select step, ok, detail from _res;
rollback;
