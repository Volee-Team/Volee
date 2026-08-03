-- 2026_07_30_doubles_notifications.sql
--
-- Migration 6: notifications for doubles (REQ-E7, REQ-R3, REQ-OM2).
--
-- ============================================================================
-- WHY AN OUTBOX RATHER THAN DIRECT SENDS
-- ============================================================================
-- `pg_net` is NOT installed on this project (checked), so Postgres cannot make
-- an HTTP call to the send-push Edge Function from inside a trigger. The
-- documented alternative — Supabase Database Webhooks — is dashboard
-- configuration, not something that can live in a migration and be reviewed.
--
-- So notifications are ENQUEUED here and drained by a sender:
--
--     RPC / trigger  ->  doubles_notifications  ->  sender  ->  APNs
--
-- This is the better shape regardless of the pg_net constraint:
--
--   * the DECISION to notify is durable, testable and auditable right now,
--     independent of whether any sender exists yet;
--   * the sender is swappable (Edge Function on a cron, the client, a queue
--     worker) without touching a single notification rule;
--   * failures and retries are visible instead of vanishing into an HTTP call
--     nobody watched;
--   * and critically, the APP CAN READ THIS TABLE DIRECTLY. In-app
--     notification banners work TODAY with no deployment at all. Only the
--     push half waits on send-push being deployed and APNs secrets being set.
--
-- ============================================================================
-- RATE LIMITING (PRD F6)
-- ============================================================================
-- F6 rates notification fatigue as a High risk: "'Any Level' blasts every
-- player in the region. A few power users will make Flex feel like spam and
-- players will disable notifications entirely — killing the feature's core
-- loop." Its mitigations include "a per-player daily notification ceiling".
--
-- The ceiling here applies ONLY to broadcasts (the Flex fan-out). A direct
-- notification — someone invited YOU, someone challenged YOUR team — always
-- goes through. Dropping those to protect someone from spam would break the
-- feature instead of the spam.

begin;

-- ---------------------------------------------------------------------------
-- 1. The outbox
-- ---------------------------------------------------------------------------

create table if not exists public.doubles_notifications (
    id            uuid primary key default gen_random_uuid(),
    recipient_id  uuid not null references public.profiles(id) on delete cascade,

    kind          text not null check (kind in (
                      'partner_invite',       -- REQ-E7
                      'partner_accepted',
                      'partner_declined',
                      'team_confirmed',
                      'challenge_received',   -- REQ-C4
                      'challenge_accepted',
                      'challenge_declined',
                      'score_reported',       -- REQ-C5, needs your confirmation
                      'score_confirmed',
                      'score_disputed',
                      'flex_request',         -- REQ-OM2 broadcast
                      'flex_response',
                      'flex_filled',
                      'season_reg_open',      -- REQ-R3 drip
                      'season_reg_midpoint',
                      'season_reg_closing',
                      'season_reg_closed'
                  )),

    title         text not null,
    body          text not null,
    -- Deep-link payload, e.g. {"type":"challenge","challengeId":"..."}.
    payload       jsonb not null default '{}'::jsonb,

    -- True for fan-out notifications, which are subject to the daily ceiling.
    is_broadcast  boolean not null default false,

    read_at       timestamptz,
    -- Set once a sender has delivered (or given up on) this row.
    sent_at       timestamptz,
    failed_at     timestamptz,
    attempts      integer not null default 0,
    last_error    text,

    created_at    timestamptz not null default now()
);

comment on table public.doubles_notifications is
    'Outbox for doubles notifications. pg_net is unavailable so triggers cannot call send-push directly; a sender drains this. The app also reads it for in-app banners, which work without any deployment.';

create index if not exists doubles_notifications_recipient_idx
    on public.doubles_notifications (recipient_id, created_at desc);
-- Partial index: the sender only ever scans undelivered rows.
create index if not exists doubles_notifications_pending_idx
    on public.doubles_notifications (created_at)
    where sent_at is null and failed_at is null;

-- ---------------------------------------------------------------------------
-- 2. Enqueue helper
-- ---------------------------------------------------------------------------

create or replace function public.doubles_notify(
    p_recipient   uuid,
    p_kind        text,
    p_title       text,
    p_body        text,
    p_payload     jsonb default '{}'::jsonb,
    p_broadcast   boolean default false
)
returns uuid
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
    v_id          uuid;
    v_today_count int;
    DAILY_CEILING constant int := 8;
begin
    if p_recipient is null then
        return null;
    end if;

    -- PRD F6: the ceiling protects against broadcast spam only. A direct
    -- notification is never dropped — being invited to a team is not spam,
    -- and silently swallowing it would break the feature rather than fix it.
    if p_broadcast then
        select count(*) into v_today_count
          from public.doubles_notifications
         where recipient_id = p_recipient
           and is_broadcast
           and created_at > now() - interval '24 hours';

        if v_today_count >= DAILY_CEILING then
            return null;
        end if;
    end if;

    insert into public.doubles_notifications
        (recipient_id, kind, title, body, payload, is_broadcast)
    values (p_recipient, p_kind, p_title, p_body, coalesce(p_payload, '{}'::jsonb), p_broadcast)
    returning id into v_id;

    return v_id;
end;
$$;

comment on function public.doubles_notify(uuid, text, text, text, jsonb, boolean) is
    'Enqueue one notification. Broadcasts are subject to a per-recipient 24h ceiling (PRD F6); direct notifications always go.';

revoke all on function public.doubles_notify(uuid, text, text, text, jsonb, boolean) from public, anon;

-- ---------------------------------------------------------------------------
-- 3. Partner invites  (REQ-E7)
-- ---------------------------------------------------------------------------
-- "Invited partners receive a notification and must accept to confirm the
-- team." The accept half already worked; this is the notification half, which
-- was the single biggest functional gap — an invitee previously only found out
-- by opening the app and looking.

create or replace function public.doubles_notify_on_invite()
returns trigger
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
    v_inviter text;
    v_ladder  text;
begin
    if new.status <> 'invited' then
        return new;
    end if;

    select p.display_name into v_inviter
      from public.doubles_teams t
      join public.profiles p on p.id = t.created_by
     where t.id = new.team_id;

    -- Don't notify someone about their own team creation.
    if exists (select 1 from public.doubles_teams t
                where t.id = new.team_id and t.created_by = new.player_id) then
        return new;
    end if;

    select l.gender || ' · ' || l.region into v_ladder
      from public.doubles_ladders l where l.id = new.ladder_id;

    perform public.doubles_notify(
        new.player_id,
        'partner_invite',
        'Doubles partner request',
        coalesce(v_inviter, 'Someone') || ' wants to team up with you for ' ||
            coalesce(v_ladder, 'doubles') || '.',
        jsonb_build_object('type','partner_invite','teamId',new.team_id)
    );
    return new;
end;
$$;

drop trigger if exists doubles_notify_on_invite_trg on public.doubles_team_members;
create trigger doubles_notify_on_invite_trg
    after insert on public.doubles_team_members
    for each row execute function public.doubles_notify_on_invite();

-- Invite answered → tell the person who asked.
create or replace function public.doubles_notify_on_invite_response()
returns trigger
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
    v_owner uuid;
    v_who   text;
begin
    if old.status <> 'invited' or new.status not in ('accepted','declined') then
        return new;
    end if;

    select t.created_by into v_owner
      from public.doubles_teams t where t.id = new.team_id;
    if v_owner is null or v_owner = new.player_id then
        return new;
    end if;

    select display_name into v_who from public.profiles where id = new.player_id;

    perform public.doubles_notify(
        v_owner,
        case when new.status = 'accepted' then 'partner_accepted' else 'partner_declined' end,
        case when new.status = 'accepted' then 'Partner confirmed' else 'Partner declined' end,
        coalesce(v_who,'Your partner') ||
          case when new.status = 'accepted'
               then ' accepted. Your team is set.'
               else ' can''t play this season.' end,
        jsonb_build_object('type','partner_response','teamId',new.team_id)
    );
    return new;
end;
$$;

drop trigger if exists doubles_notify_on_invite_response_trg on public.doubles_team_members;
create trigger doubles_notify_on_invite_response_trg
    after update of status on public.doubles_team_members
    for each row execute function public.doubles_notify_on_invite_response();

-- ---------------------------------------------------------------------------
-- 4. Challenges and scores  (REQ-C4, REQ-C5)
-- ---------------------------------------------------------------------------
-- Notifies every ACCEPTED member of the relevant team, because REQ-T1 lets any
-- member act for the team — so any member needs to know.

create or replace function public.doubles_notify_team(
    p_team    uuid,
    p_kind    text,
    p_title   text,
    p_body    text,
    p_payload jsonb default '{}'::jsonb,
    p_exclude uuid default null
)
returns void
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare r record;
begin
    for r in
        select player_id from public.doubles_team_members
         where team_id = p_team and status = 'accepted'
           and (p_exclude is null or player_id <> p_exclude)
    loop
        perform public.doubles_notify(r.player_id, p_kind, p_title, p_body, p_payload);
    end loop;
end;
$$;

create or replace function public.doubles_notify_on_challenge()
returns trigger
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare v_them text;
begin
    if tg_op = 'INSERT' then
        select string_agg(p.display_name, ' & ') into v_them
          from public.doubles_team_members tm
          join public.profiles p on p.id = tm.player_id
         where tm.team_id = new.challenger_team_id and tm.status='accepted';

        perform public.doubles_notify_team(
            new.challenged_team_id, 'challenge_received',
            'New doubles challenge',
            coalesce(v_them,'A team') || ' challenged your team.',
            jsonb_build_object('type','challenge','challengeId',new.id));
        return new;
    end if;

    -- Answered → tell the challenger.
    if old.state = 'sent' and new.state in ('accepted','declined') then
        select string_agg(p.display_name, ' & ') into v_them
          from public.doubles_team_members tm
          join public.profiles p on p.id = tm.player_id
         where tm.team_id = new.challenged_team_id and tm.status='accepted';

        perform public.doubles_notify_team(
            new.challenger_team_id,
            case when new.state='accepted' then 'challenge_accepted' else 'challenge_declined' end,
            case when new.state='accepted' then 'Challenge accepted' else 'Challenge declined' end,
            coalesce(v_them,'They') ||
              case when new.state='accepted' then ' accepted. Go play.' else ' declined.' end,
            jsonb_build_object('type','challenge','challengeId',new.id));
    end if;

    return new;
end;
$$;

drop trigger if exists doubles_notify_on_challenge_trg on public.doubles_challenges;
create trigger doubles_notify_on_challenge_trg
    after insert or update of state on public.doubles_challenges
    for each row execute function public.doubles_notify_on_challenge();

-- REQ-C5: the other team must confirm, so they're the ones who need telling.
create or replace function public.doubles_notify_on_match()
returns trigger
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
    v_c            record;
    v_reporter_team uuid;
    v_other_team    uuid;
begin
    select * into v_c from public.doubles_challenges where id = new.challenge_id;
    if v_c.id is null then return new; end if;

    if tg_op = 'INSERT' then
        v_reporter_team := case
            when public.doubles_is_team_member(v_c.challenger_team_id, new.reported_by)
                then v_c.challenger_team_id else v_c.challenged_team_id end;
        v_other_team := case when v_reporter_team = v_c.challenger_team_id
                             then v_c.challenged_team_id else v_c.challenger_team_id end;

        perform public.doubles_notify_team(
            v_other_team, 'score_reported',
            'Score needs your confirmation',
            'The other team reported a result. Confirm it so it counts.',
            jsonb_build_object('type','match','matchId',new.id,'challengeId',v_c.id));
        return new;
    end if;

    if old.status = 'pending_confirm' and new.status in ('confirmed','disputed') then
        perform public.doubles_notify_team(
            case when public.doubles_is_team_member(v_c.challenger_team_id, new.reported_by)
                 then v_c.challenger_team_id else v_c.challenged_team_id end,
            case when new.status='confirmed' then 'score_confirmed' else 'score_disputed' end,
            case when new.status='confirmed' then 'Result confirmed' else 'Result disputed' end,
            case when new.status='confirmed'
                 then 'The match is final and standings are updated.'
                 else 'The other team disputed the score.' end,
            jsonb_build_object('type','match','matchId',new.id));
    end if;

    return new;
end;
$$;

drop trigger if exists doubles_notify_on_match_trg on public.doubles_matches;
create trigger doubles_notify_on_match_trg
    after insert or update of status on public.doubles_matches
    for each row execute function public.doubles_notify_on_match();

-- ---------------------------------------------------------------------------
-- 5. Flex broadcast  (REQ-OM2, REQ-NF1..NF3)
-- ---------------------------------------------------------------------------
-- "The system notifies eligible players per the requester's filters." This is
-- the SAME predicate as doubles_flex_feed — kept deliberately identical so the
-- set of people notified is exactly the set who can see it. Divergence between
-- those two is how you get notifications for matches a player can't open.
--
-- 🚨 The bracket filter is first, as everywhere else in doubles.

create or replace function public.doubles_notify_on_flex_request()
returns trigger
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
    v_host  text;
    v_when  text;
    r       record;
    v_sent  int := 0;
    FAN_OUT_CAP constant int := 200;
begin
    select string_agg(display_name, ' & ')
      into v_host
      from public.profiles
     where id = new.created_by or (new.partner_id is not null and id = new.partner_id);

    v_when := to_char(new.scheduled_for, 'Dy DD Mon at HH12:MIam');

    for r in
        select p.id
        from public.profiles p
        where p.id <> new.created_by
          and (new.partner_id is null or p.id <> new.partner_id)
          and coalesce(p.is_managing_parent,false) = false
          -- 🚨 bracket wall, first
          and public.doubles_bracket_of(p.id) = new.bracket
          -- REQ-NF1 / NF2
          and (new.filter_any_level
               or (p.ntrp is not null and p.ntrp = any (new.filter_levels)))
          -- REQ-NF3
          and (new.filter_gender = 'Both' or p.gender = new.filter_gender)
          -- blocks, both directions
          and not exists (
              select 1 from public.blocks b
               where (b.blocker_id = p.id and b.blocked_id = new.created_by)
                  or (b.blocker_id = new.created_by and b.blocked_id = p.id))
        limit FAN_OUT_CAP
    loop
        if public.doubles_notify(
              r.id, 'flex_request',
              case when new.is_mixed then 'Mixed doubles match' else 'Doubles match' end,
              coalesce(v_host,'Someone') || ' is looking for players — ' || v_when || '.',
              jsonb_build_object('type','flex','requestId',new.id),
              true   -- broadcast: subject to the daily ceiling (PRD F6)
           ) is not null
        then
            v_sent := v_sent + 1;
        end if;
    end loop;

    return new;
end;
$$;

drop trigger if exists doubles_notify_on_flex_request_trg on public.doubles_flex_requests;
create trigger doubles_notify_on_flex_request_trg
    after insert on public.doubles_flex_requests
    for each row execute function public.doubles_notify_on_flex_request();

-- Someone offered to join / the match filled.
create or replace function public.doubles_notify_on_flex_response()
returns trigger
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
    v_req  record;
    v_who  text;
begin
    select * into v_req from public.doubles_flex_requests where id = new.request_id;
    if v_req.id is null then return new; end if;

    select display_name into v_who from public.profiles where id = new.responder_id;

    if new.state = 'accepted' then
        perform public.doubles_notify(
            v_req.created_by, 'flex_filled', 'Your match is set',
            coalesce(v_who,'Someone') || ' is in. You''re on for ' ||
              to_char(v_req.scheduled_for, 'Dy DD Mon') || '.',
            jsonb_build_object('type','flex','requestId',v_req.id));
        perform public.doubles_notify(
            new.responder_id, 'flex_filled', 'You''re in',
            'You joined a match on ' || to_char(v_req.scheduled_for,'Dy DD Mon') || '.',
            jsonb_build_object('type','flex','requestId',v_req.id));
    elsif new.state = 'interested' then
        perform public.doubles_notify(
            v_req.created_by, 'flex_response', 'Someone wants to join',
            coalesce(v_who,'A player') || ' asked to join your match.',
            jsonb_build_object('type','flex','requestId',v_req.id));
    end if;

    return new;
end;
$$;

drop trigger if exists doubles_notify_on_flex_response_trg on public.doubles_flex_responses;
create trigger doubles_notify_on_flex_response_trg
    after insert or update of state on public.doubles_flex_responses
    for each row execute function public.doubles_notify_on_flex_response();

-- ---------------------------------------------------------------------------
-- 6. Season drip campaign  (REQ-R3)
-- ---------------------------------------------------------------------------
-- "registration open → mid-window reminder → 48-hour closing warning →
-- registration closed."
--
-- Idempotent by design: it checks whether a given stage has already been sent
-- to a given player before enqueuing, so running it twice in a day (or a cron
-- misfire) can't double-notify. That matters more than usual here — F6 says
-- players will mute the app if it gets noisy.
--
-- Schedule with pg_cron (installed on this project):
--     select cron.schedule('doubles-season-drip', '0 17 * * *',
--                          $$select public.doubles_run_season_drip()$$);
-- NOT scheduled by this migration — turning on a recurring job that messages
-- real users is a product decision, not a migration side effect.

create or replace function public.doubles_run_season_drip()
returns integer
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
    s        record;
    p        record;
    v_stage  text;
    v_title  text;
    v_body   text;
    v_count  int := 0;
begin
    for s in
        select * from public.doubles_seasons
         where state in ('registration_open','late_registration')
    loop
        -- Which stage is this season in today?
        if current_date >= s.registration_closes_on then
            v_stage := 'season_reg_closed';
            v_title := 'Late registration is closing';
            v_body  := s.name || ' closes to new teams on ' ||
                       to_char(s.late_registration_ends_on,'DD Mon') || '.';
        elsif s.registration_closes_on - current_date <= 2 then
            v_stage := 'season_reg_closing';
            v_title := '48 hours left to register';
            v_body  := 'Registration for ' || s.name || ' closes on ' ||
                       to_char(s.registration_closes_on,'DD Mon') || '.';
        elsif current_date >= (s.registration_opens_on
                               + ((s.registration_closes_on - s.registration_opens_on) / 2)) then
            v_stage := 'season_reg_midpoint';
            v_title := 'Still looking for a partner?';
            v_body  := s.name || ' registration is open until ' ||
                       to_char(s.registration_closes_on,'DD Mon') || '.';
        else
            v_stage := 'season_reg_open';
            v_title := 'Doubles registration is open';
            v_body  := s.name || ' is open for team registration.';
        end if;

        for p in
            select pr.id
            from public.profiles pr
            where coalesce(pr.is_managing_parent,false) = false
              and public.doubles_bracket_of(pr.id) = s.bracket     -- 🚨 wall
              and pr.ntrp is not null                              -- REQ-E3
              -- Not already on a team for this season.
              and not exists (
                  select 1
                    from public.doubles_team_members tm
                    join public.doubles_ladders l on l.id = tm.ladder_id
                   where tm.player_id = pr.id
                     and l.season_id = s.id
                     and tm.status in ('invited','accepted'))
              -- Idempotent: this stage hasn't already gone to this player.
              and not exists (
                  select 1 from public.doubles_notifications n
                   where n.recipient_id = pr.id
                     and n.kind = v_stage
                     and n.payload ->> 'seasonId' = s.id::text)
        loop
            if public.doubles_notify(p.id, v_stage, v_title, v_body,
                   jsonb_build_object('type','season','seasonId',s.id), true) is not null
            then
                v_count := v_count + 1;
            end if;
        end loop;
    end loop;

    return v_count;
end;
$$;

comment on function public.doubles_run_season_drip() is
    'REQ-R3 drip campaign. Idempotent per (player, stage, season). Intended for pg_cron; deliberately NOT scheduled by the migration.';

revoke all on function public.doubles_run_season_drip() from public, anon;

-- ---------------------------------------------------------------------------
-- 7. Read + mark-read for the client
-- ---------------------------------------------------------------------------

create or replace function public.doubles_mark_notifications_read(p_ids uuid[])
returns integer
language sql
security definer
set search_path = public, pg_temp
as $$
    with upd as (
        update public.doubles_notifications
           set read_at = now()
         where recipient_id = auth.uid()
           and id = any (p_ids)
           and read_at is null
        returning 1
    ) select count(*)::int from upd;
$$;

revoke all on function public.doubles_mark_notifications_read(uuid[]) from public, anon;
grant execute on function public.doubles_mark_notifications_read(uuid[]) to authenticated;

-- ---------------------------------------------------------------------------
-- 8. RLS — you see only your own
-- ---------------------------------------------------------------------------

alter table public.doubles_notifications enable row level security;

drop policy if exists doubles_notifications_select_own on public.doubles_notifications;
create policy doubles_notifications_select_own
    on public.doubles_notifications
    for select
    to authenticated
    using (recipient_id = auth.uid());

revoke insert, update, delete on public.doubles_notifications from authenticated, anon;

commit;
