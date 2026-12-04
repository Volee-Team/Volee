-- 2026_07_30_doubles_flex_my_matches.sql
--
-- Migration 8: fix a Flex Play black hole.
--
-- BUG: joining an open match made it vanish with no trace.
--
--   * doubles_flex_feed returns only state='open', and responding sets the
--     request to 'filled' — so it correctly leaves the feed;
--   * but "Your requests" read doubles_flex_requests WHERE created_by = me,
--     which only ever matched matches you POSTED.
--
-- So a player who joined someone else's match had confirmed a real, scheduled
-- game and could see it nowhere: not in the feed, not in their own list. The
-- data was right the whole time — there was simply no read that returned it.
--
-- This adds the missing read: every Flex request the caller is involved in by
-- ANY route, with which route it was, so the UI can label it. Involvement is
-- the union of three things that were never queried together:
--
--     host        — you created it
--     partner     — you were named as the poster's partner
--     joined      — you responded and were accepted (or are awaiting approval)
--
-- Includes everyone's names so a card can say who you're playing with,
-- which is the first thing you want once a match is set.

begin;

create or replace function public.doubles_flex_my_matches()
returns table (
    id               uuid,
    created_by       uuid,
    state            text,
    my_role          text,          -- 'host' | 'partner' | 'joined' | 'pending'
    scheduled_for    timestamptz,
    duration_minutes integer,
    location_name    text,
    city             text,
    is_mixed         boolean,
    host_names       text,
    joined_names     text,
    response_count   integer
)
language sql
stable
security definer
set search_path = public, pg_temp
as $$
    with me as (select auth.uid() as id),
    involved as (
        select r.*,
               case
                   when r.created_by = (select id from me)              then 'host'
                   when r.partner_id = (select id from me)              then 'partner'
                   when exists (select 1 from public.doubles_flex_responses x
                                 where x.request_id = r.id
                                   and x.responder_id = (select id from me)
                                   and x.state = 'accepted')            then 'joined'
                   else 'pending'
               end as role
        from public.doubles_flex_requests r
        where r.state in ('open','filled')
          and (
              r.created_by = (select id from me)
              or r.partner_id = (select id from me)
              or exists (select 1 from public.doubles_flex_responses x
                          where x.request_id = r.id
                            and x.responder_id = (select id from me)
                            and x.state in ('interested','accepted'))
          )
    )
    select
        i.id, i.created_by, i.state, i.role,
        i.scheduled_for, i.duration_minutes, i.location_name, i.city, i.is_mixed,
        -- Who posted it (and their partner, if they had one).
        (select string_agg(p.display_name, ' & ' order by p.display_name)
           from public.profiles p
          where p.id = i.created_by
             or (i.partner_id is not null and p.id = i.partner_id)),
        -- Who filled the other side.
        (select string_agg(p2.display_name, ' & ' order by p2.display_name)
           from public.doubles_flex_responses x
           join public.profiles p2 on p2.id = x.responder_id
          where x.request_id = i.id and x.state = 'accepted'),
        (select count(*)::int from public.doubles_flex_responses x
          where x.request_id = i.id and x.state in ('interested','accepted'))
    from involved i
    order by i.scheduled_for asc;
$$;

comment on function public.doubles_flex_my_matches() is
    'Every Flex request the caller is involved in — as host, named partner, or accepted responder. Fixes matches vanishing after you joined them: the feed shows only open requests and the old read matched only ones you created.';

revoke all on function public.doubles_flex_my_matches() from public, anon;
grant execute on function public.doubles_flex_my_matches() to authenticated;

commit;
