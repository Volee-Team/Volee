-- ============================================================================
-- Inactive teams drop below active ones (PRD risk F3, John 2026-09-30)
-- ============================================================================
-- Anyone can challenge anyone, but nothing made a team accept, so a top team
-- could sit on its position by declining or ignoring every challenge.
--
-- Rule: a team that dodged a competitive challenge (declined it, or let it
-- expire) and has not accepted or played a match in the 7 days since its
-- last one is INACTIVE. Inactive teams are listed below every active team.
-- Their record is untouched, and accepting or playing a match puts them
-- straight back where their record says. A team nobody has challenged is
-- never inactive (REQ-ST5/ST6 still hold for them).

begin;

create or replace function public.doubles_team_inactive(p_team uuid)
returns boolean
language sql
stable security definer
set search_path to 'public', 'pg_temp'
as $$
  with t as (
    select id, coalesce(confirmed_at, created_at) as since
      from doubles_teams where id = p_team and state = 'confirmed'
  ),
  dodge as (
    select max(coalesce(c.responded_at, c.updated_at)) as at
      from doubles_challenges c
     where c.challenged_team_id = p_team
       and c.match_kind = 'competitive'
       and c.state in ('declined', 'expired')
  ),
  active as (
    -- The last time this team agreed to a match or played one, on either
    -- side of the challenge.
    select max(greatest(c.responded_at, m.played_at, m.reported_at)) as at
      from doubles_challenges c
      left join doubles_matches m on m.challenge_id = c.id
     where (c.challenger_team_id = p_team or c.challenged_team_id = p_team)
       and c.state in ('accepted', 'scheduled', 'played', 'reported', 'confirmed')
  )
  select coalesce((
    select dodge.at is not null
       and dodge.at > coalesce(active.at, '-infinity'::timestamptz)
       and coalesce(active.at, t.since) < now() - interval '7 days'
      from t, dodge, active
  ), false);
$$;

revoke all on function public.doubles_team_inactive(uuid) from public, anon;
grant execute on function public.doubles_team_inactive(uuid) to authenticated;

-- Standings: inactive teams rank after active ones; new trailing column.
do $$
declare
    def  text := pg_get_viewdef('public.doubles_standings'::regclass);
    opts text[] := (select reloptions from pg_class where oid = 'public.doubles_standings'::regclass);
    a1   text := 'PARTITION BY t.ladder_id ORDER BY';
    a2   text := 'END AS win_ratio';
begin
    if position(a1 in def) = 0 or position(a2 in def) = 0 or position('AS inactive' in def) > 0 then
        raise exception 'doubles_standings changed shape; update this migration';
    end if;
    def := replace(def, a1, a1 || ' doubles_team_inactive(t.id),');
    def := replace(def, a2, a2 || ', doubles_team_inactive(t.id) AS inactive');
    execute format('create or replace view public.doubles_standings %s as %s',
                   case when opts is null then '' else 'with (' || array_to_string(opts, ', ') || ')' end,
                   def);
end $$;

-- Tell a team when it goes inactive, at most once a week, so the drop
-- isn't a mystery.
alter table public.doubles_notifications drop constraint doubles_notifications_kind_check;
alter table public.doubles_notifications add constraint doubles_notifications_kind_check
    check (kind = any (array[
        'partner_invite','partner_accepted','partner_declined','team_confirmed','team_dissolved',
        'invite_expired','challenge_received','challenge_accepted','challenge_declined',
        'score_reported','score_confirmed','score_disputed','flex_request','flex_response',
        'flex_filled','season_reg_open','season_reg_midpoint','season_reg_closing',
        'season_reg_closed','invite_claimed','family_kid_turning_18','family_transfer',
        'team_inactive']));

create or replace function public.doubles_nudge_inactive_teams()
returns integer
language plpgsql
security definer
set search_path to 'public', 'pg_temp'
as $$
declare
    r record;
    n int := 0;
begin
    for r in
        select t.id, t.name
          from doubles_teams t
          join doubles_ladders l on l.id = t.ladder_id
          join doubles_seasons s on s.id = l.season_id
         where t.state = 'confirmed'
           and s.state in ('late_registration', 'active')
           and doubles_team_inactive(t.id)
           and not exists (
               select 1 from doubles_notifications nf
                where nf.kind = 'team_inactive'
                  and nf.payload ->> 'teamId' = t.id::text
                  and nf.created_at > now() - interval '7 days')
    loop
        begin
            perform doubles_notify_team(
                r.id, 'team_inactive',
                'Your team is inactive',
                coalesce(r.name, 'Your team') || ' passed on a challenge and hasn''t played in a week, so it''s listed below the active teams. Accept or play a match to get your spot back.',
                jsonb_build_object('type', 'team', 'teamId', r.id), null);
            n := n + 1;
        exception when others then
            raise warning 'doubles_nudge_inactive_teams: team % failed: %', r.id, sqlerrm;
        end;
    end loop;
    return n;
end;
$$;

revoke all on function public.doubles_nudge_inactive_teams() from public, anon, authenticated;

select cron.unschedule('doubles_nudge_inactive_teams')
 where exists (select 1 from cron.job where jobname = 'doubles_nudge_inactive_teams');
select cron.schedule('doubles_nudge_inactive_teams', '0 16 * * *',
                     $$select public.doubles_nudge_inactive_teams()$$);

commit;
