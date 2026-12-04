-- 2026_09_18_challenge_expiry_and_age_guards.sql
--
-- Two small server-side rules from the 2026-09-16 to-do list.
--
-- 1. DOUBLES CHALLENGE EXPIRY (REQ-C4 'expired', PRD F3)
--    A challenge nobody answered stayed 'sent' forever. It now expires when
--    EITHER the proposed match time has passed OR it is 7 days old,
--    whichever comes first. The challenger's team is told. Runs every 30
--    minutes. (John was asked to pick a rule in the to-do doc; this takes
--    both, since a challenge for a time that has gone is dead either way.)
--
-- 2. AGE GUARDS (defects 03/05/07)
--    The age rules lived only in the app. Now, whenever a date of birth is
--    written: nobody under 7, and a family 'kid' member must be under 18.
--    Fires only when date_of_birth actually changes, so the legacy adults
--    already stuck in kid rows can still update the rest of their profile
--    until the account transfer moves them out.

begin;

-- 1. Expiry ------------------------------------------------------------------

create or replace function public.doubles_expire_stale_challenges()
returns integer
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
    r record;
    n int := 0;
    v_them text;
begin
    for r in
        select c.id, c.challenger_team_id, c.challenged_team_id, c.scheduled_for
          from public.doubles_challenges c
         where c.state = 'sent'
           and (c.created_at < now() - interval '7 days'
                or (c.scheduled_for is not null and c.scheduled_for < now()))
    loop
        begin
            update public.doubles_challenges
               set state = 'expired', updated_at = now()
             where id = r.id and state = 'sent';

            select coalesce(name, 'The other team') into v_them
              from public.doubles_teams where id = r.challenged_team_id;

            perform public.doubles_notify_team(
                r.challenger_team_id, 'challenge_declined',
                'Challenge expired',
                v_them || ' didn''t answer in time, so the challenge has expired. You can send another.',
                jsonb_build_object('type','challenge','challengeId', r.id));
            n := n + 1;
        exception when others then
            raise warning 'doubles_expire_stale_challenges failed for %: %', r.id, sqlerrm;
        end;
    end loop;
    return n;
end;
$$;

comment on function public.doubles_expire_stale_challenges() is
    'Cron: a sent doubles challenge expires once its proposed time passes or it is 7 days old. Challenger team notified.';
revoke all on function public.doubles_expire_stale_challenges() from public, anon, authenticated;

-- 2. Age guards --------------------------------------------------------------

create or replace function public.profiles_age_guard()
returns trigger
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
    v_age int;
begin
    if new.date_of_birth is null then
        return new;
    end if;
    if tg_op = 'UPDATE' and new.date_of_birth is not distinct from old.date_of_birth then
        return new;
    end if;

    v_age := date_part('year', age(current_date, new.date_of_birth))::int;

    if new.date_of_birth > current_date or v_age < 7 then
        raise exception 'Players need to be at least 7 to play on Volee.'
            using errcode = 'check_violation';
    end if;

    if v_age >= 18 and exists (
        select 1 from public.family_members fm
         where fm.user_id = new.id and fm.role = 'kid')
    then
        raise exception 'Family members who are 18 or older need their own account.'
            using errcode = 'check_violation';
    end if;

    return new;
end;
$$;

drop trigger if exists profiles_age_guard_trg on public.profiles;
create trigger profiles_age_guard_trg
    before insert or update of date_of_birth on public.profiles
    for each row execute function public.profiles_age_guard();

-- And the other direction: an existing adult profile can't be ADDED as a kid.
create or replace function public.family_members_kid_age_guard()
returns trigger
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare v_dob date;
begin
    if new.role <> 'kid' then return new; end if;
    select date_of_birth into v_dob from public.profiles where id = new.user_id;
    if v_dob is not null and v_dob <= current_date - interval '18 years' then
        raise exception 'Family members who are 18 or older need their own account.'
            using errcode = 'check_violation';
    end if;
    return new;
end;
$$;

drop trigger if exists family_members_kid_age_guard_trg on public.family_members;
create trigger family_members_kid_age_guard_trg
    before insert on public.family_members
    for each row execute function public.family_members_kid_age_guard();

commit;

select cron.unschedule('doubles_expire_stale_challenges')
 where exists (select 1 from cron.job where jobname = 'doubles_expire_stale_challenges');
select cron.schedule('doubles_expire_stale_challenges', '*/30 * * * *',
                     $$select public.doubles_expire_stale_challenges();$$);
