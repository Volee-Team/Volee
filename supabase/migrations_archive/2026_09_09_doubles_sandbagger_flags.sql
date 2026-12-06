-- 2026_09_09_doubles_sandbagger_flags.sql
--
-- REQ-SB1..SB4, John 2026-09-09: "Add this."
--
-- WHAT THIS IS
--   * SB1: after a CONFIRMED competitive match, anyone who played it can flag
--     a player on the other team as playing well below their rating.
--   * SB2: flags accumulate per player per season; five triggers review.
--   * SB3: outcomes (rating bump, disqualification, ban) are NOT automated --
--     PRD Q1 says that policy isn't written. Reaching five writes a row to
--     doubles_admin_alerts so it's impossible to miss, and that's where a
--     human picks it up.
--   * SB4: nothing here is readable by players. The tables are SELECT-locked
--     to the service role; the only client-callable pieces are the flag RPC
--     and a lookup of who you may flag.
--
-- WHAT IT IS NOT
--   John asked for a text to 563-552-9196 on each flag. There is no SMS
--   provider on this project (no Twilio, no pg_net, send-push never
--   deployed), so a text is a separate integration. The alert row carries
--   everything a text would; a sender can drain it later, same pattern as
--   doubles_notifications. The number is recorded in the table comment so it
--   isn't lost.
--
-- ABUSE GUARDS (PRD F8)
--   * one flag per (match, flagger, flagged);
--   * you may flag only someone on the OTHER team of a match you were in;
--   * three flags per flagger per season;
--   * a flag from someone with fewer than three confirmed matches is stored
--     with weight 0 -- kept for the record, not counted toward the five.

begin;

create table if not exists public.doubles_sandbag_flags (
    id                 uuid primary key default gen_random_uuid(),
    match_id           uuid not null references public.doubles_matches(id) on delete cascade,
    season_id          uuid not null references public.doubles_seasons(id) on delete cascade,
    flagger_id         uuid not null references public.profiles(id) on delete cascade,
    flagged_player_id  uuid not null references public.profiles(id) on delete cascade,
    reason             text check (reason is null or char_length(reason) <= 300),
    -- 1 = counts toward review; 0 = flagger too new to weigh (F8).
    weight             smallint not null default 1 check (weight in (0, 1)),
    created_at         timestamptz not null default now(),
    constraint doubles_sandbag_flags_once unique (match_id, flagger_id, flagged_player_id)
);

comment on table public.doubles_sandbag_flags is
    'REQ-SB1/SB2: suspected-sandbagger flags, one per (match, flagger, flagged). Admin-only read (SB4).';

create index if not exists doubles_sandbag_flags_player_season_idx
    on public.doubles_sandbag_flags (flagged_player_id, season_id);

create table if not exists public.doubles_admin_alerts (
    id                 uuid primary key default gen_random_uuid(),
    kind               text not null check (kind in ('sandbagger_review')),
    subject_player_id  uuid references public.profiles(id) on delete cascade,
    season_id          uuid references public.doubles_seasons(id) on delete cascade,
    detail             text not null,
    created_at         timestamptz not null default now(),
    acknowledged_at    timestamptz
);

comment on table public.doubles_admin_alerts is
    'Things a human must look at. sandbagger_review fires at five weighted flags in a season (REQ-SB2). Intended recipient: John, 563-552-9196 -- no SMS sender exists yet, so read this table.';

alter table public.doubles_sandbag_flags enable row level security;
alter table public.doubles_admin_alerts enable row level security;
-- No policies on purpose: only the service role and SECURITY DEFINER
-- functions can touch either table (SB4).
revoke all on public.doubles_sandbag_flags from public, anon, authenticated;
revoke all on public.doubles_admin_alerts from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- Who may I flag on this match? The opposing pair if a lineup was named,
-- otherwise the opposing team's accepted roster.
-- ---------------------------------------------------------------------------

create or replace function public.doubles_sandbag_candidates(p_match_id uuid)
returns table (player_id uuid, display_name text)
language plpgsql
stable
security definer
set search_path = public, pg_temp
as $$
declare
    v_caller uuid := auth.uid();
    v_m      record;
    v_c      record;
    v_theirs uuid;
    v_lineup uuid[];
begin
    if v_caller is null then return; end if;

    select * into v_m from public.doubles_matches where id = p_match_id;
    if v_m.id is null or v_m.status <> 'confirmed' then return; end if;
    select * into v_c from public.doubles_challenges where id = v_m.challenge_id;
    if v_c.match_kind <> 'competitive' then return; end if;

    if public.doubles_is_team_member(v_c.challenger_team_id, v_caller) then
        v_theirs := v_c.challenged_team_id; v_lineup := v_c.challenged_players;
    elsif public.doubles_is_team_member(v_c.challenged_team_id, v_caller) then
        v_theirs := v_c.challenger_team_id; v_lineup := v_c.challenger_players;
    else
        return;
    end if;

    return query
        select p.id, p.display_name
          from public.doubles_team_members tm
          join public.profiles p on p.id = tm.player_id
         where tm.team_id = v_theirs
           and tm.status = 'accepted'
           and (v_lineup is null or tm.player_id = any (v_lineup))
         order by p.display_name;
end;
$$;

revoke all on function public.doubles_sandbag_candidates(uuid) from public, anon;
grant execute on function public.doubles_sandbag_candidates(uuid) to authenticated;

-- ---------------------------------------------------------------------------
-- The flag
-- ---------------------------------------------------------------------------

create or replace function public.doubles_flag_sandbagger(
    p_match_id  uuid,
    p_player_id uuid,
    p_reason    text default null
)
returns uuid
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
    v_caller   uuid := auth.uid();
    v_season   uuid;
    v_ok       boolean;
    v_played   int;
    v_mine     int;
    v_weight   smallint;
    v_id       uuid;
    v_count    int;
    v_name     text;
    v_sname    text;
begin
    if v_caller is null then
        raise exception 'You must be signed in.' using errcode = '42501';
    end if;
    if p_player_id = v_caller then
        raise exception 'You can''t flag yourself.' using errcode = 'check_violation';
    end if;

    -- Must be someone the candidates function would have offered.
    select exists (select 1 from public.doubles_sandbag_candidates(p_match_id) c
                    where c.player_id = p_player_id) into v_ok;
    if not v_ok then
        raise exception 'You can only flag a player on the other team of a confirmed match you played.'
            using errcode = 'check_violation';
    end if;

    select l.season_id into v_season
      from public.doubles_matches m
      join public.doubles_ladders l on l.id = m.ladder_id
     where m.id = p_match_id;

    -- F8: three flags per flagger per season.
    select count(*) into v_mine
      from public.doubles_sandbag_flags
     where flagger_id = v_caller and season_id = v_season;
    if v_mine >= 3 then
        raise exception 'You''ve used your three flags for this season.'
            using errcode = 'check_violation';
    end if;

    -- F8: a flag only weighs once you've played three confirmed matches.
    select count(*) into v_played
      from public.doubles_matches m
      join public.doubles_challenges c on c.id = m.challenge_id
     where m.status = 'confirmed'
       and (public.doubles_is_team_member(c.challenger_team_id, v_caller)
         or public.doubles_is_team_member(c.challenged_team_id, v_caller));
    v_weight := case when v_played >= 3 then 1 else 0 end;

    insert into public.doubles_sandbag_flags
        (match_id, season_id, flagger_id, flagged_player_id, reason, weight)
    values (p_match_id, v_season, v_caller, p_player_id,
            nullif(btrim(coalesce(p_reason, '')), ''), v_weight)
    on conflict (match_id, flagger_id, flagged_player_id) do update
        set reason = excluded.reason
    returning id into v_id;

    -- SB2: five weighted flags in a season -> review.
    select coalesce(sum(weight), 0) into v_count
      from public.doubles_sandbag_flags
     where flagged_player_id = p_player_id and season_id = v_season;

    if v_count >= 5 and not exists (
        select 1 from public.doubles_admin_alerts a
         where a.kind = 'sandbagger_review'
           and a.subject_player_id = p_player_id
           and a.season_id = v_season
           and a.acknowledged_at is null)
    then
        select display_name into v_name from public.profiles where id = p_player_id;
        select name into v_sname from public.doubles_seasons where id = v_season;
        insert into public.doubles_admin_alerts (kind, subject_player_id, season_id, detail)
        values ('sandbagger_review', p_player_id, v_season,
                coalesce(v_name, 'A player') || ' has ' || v_count ||
                ' sandbagger flags in ' || coalesce(v_sname, 'this season') ||
                ' and needs review (REQ-SB2).');
    end if;

    return v_id;
end;
$$;

comment on function public.doubles_flag_sandbagger(uuid, uuid, text) is
    'REQ-SB1: flag an opponent from a confirmed competitive match. Three per flagger per season; weight 0 until the flagger has three confirmed matches. Five weighted flags raise a doubles_admin_alerts row.';

revoke all on function public.doubles_flag_sandbagger(uuid, uuid, text) from public, anon;
grant execute on function public.doubles_flag_sandbagger(uuid, uuid, text) to authenticated;

-- ---------------------------------------------------------------------------
-- The review view. Service role only (SB4).
-- ---------------------------------------------------------------------------

create or replace view public.doubles_sandbag_summary as
select f.flagged_player_id,
       p.display_name,
       p.ntrp,
       f.season_id,
       s.name                           as season_name,
       count(*)                         as flags_total,
       coalesce(sum(f.weight), 0)       as flags_weighted,
       count(distinct f.flagger_id)     as distinct_flaggers,
       max(f.created_at)                as last_flagged_at,
       coalesce(sum(f.weight), 0) >= 5  as needs_review
  from public.doubles_sandbag_flags f
  join public.profiles p        on p.id = f.flagged_player_id
  join public.doubles_seasons s on s.id = f.season_id
 group by f.flagged_player_id, p.display_name, p.ntrp, f.season_id, s.name;

revoke all on public.doubles_sandbag_summary from public, anon, authenticated;

commit;
