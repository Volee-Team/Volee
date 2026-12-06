-- Security audit 2026-11-18 (low): supabase/doubles:doubles_bracket_of+doubles_partner_eligible:arbitrary-subject-bracket-oracle
--
-- Both definer helpers are callable by any signed-in user with any user id
-- and bypass profiles RLS, so an adult could learn whether an account is a
-- minor (and hidden accounts' NTRP/name). Now, when called by a user:
--   * doubles_bracket_of answers only for the caller or for players the
--     caller can already see (same_bracket_as_me, which also hides hidden
--     profiles and keeps the admin bypass); otherwise NULL.
--   * doubles_partner_eligible returns one generic refusal for anyone the
--     caller cannot see.
-- Server paths with no JWT (cron) are unchanged. Every in-database caller
-- either passes the caller's own id, filters with "= bracket" (NULL drops
-- the row) or checks "is distinct from" (NULL raises), so a NULL fails closed.

begin;

create or replace function public.doubles_bracket_of(target uuid)
returns text
language sql
stable
security definer
set search_path = ''
as $$
  select case
    when p.id is null then null
    when auth.uid() is not null
         and p.id <> auth.uid()
         and not coalesce(public.same_bracket_as_me(p.id), false) then null
    when public.profile_is_minor(p.date_of_birth, p.tier, p.ntrp, p.is_managing_parent) then 'junior'
    else 'adult'
  end
  from public.profiles p
  where p.id = target;
$$;

create or replace function public.doubles_partner_eligible(player_a uuid, player_b uuid, p_ladder_id uuid default null::uuid)
returns table(eligible boolean, reason text)
language plpgsql
stable security definer
set search_path to 'public', 'pg_temp'
as $function$
declare
    a record;
    b record;
    v_taken text;
begin
    if player_a = player_b then
        return query select false, 'You cannot partner with yourself.'::text;
        return;
    end if;

    -- Audit 2026-11-18: callable directly by any signed-in user with any ids,
    -- so it must not reveal anything about players the caller cannot see
    -- (minor/adult status, hidden accounts, NTRP, names, existence).
    if auth.uid() is not null and not (
           (player_a = auth.uid() or coalesce(public.same_bracket_as_me(player_a), false))
       and (player_b = auth.uid() or coalesce(public.same_bracket_as_me(player_b), false))) then
        return query select false, 'That player is not available.'::text;
        return;
    end if;

    select id, ntrp, ntrp_source, tier, age_group, gender, display_name into a
      from public.profiles where id = player_a;
    select id, ntrp, ntrp_source, tier, age_group, gender, display_name into b
      from public.profiles where id = player_b;

    if a.id is null or b.id is null then
        return query select false, 'One of these players could not be found.'::text;
        return;
    end if;

    -- 🚨 Cross-bracket pairing is never legal.
    if public.doubles_bracket_of(player_a) is distinct from
       public.doubles_bracket_of(player_b) then
        return query select false,
            'Adults and juniors cannot be partners.'::text;
        return;
    end if;

    if a.gender is null or b.gender is null then
        return query select false,
            'Both players need a gender on their profile to register for a competitive ladder.'::text;
        return;
    end if;

    if a.gender <> b.gender then
        return query select false,
            'Competitive doubles ladders are not mixed. Both partners must be on the same ladder.'::text;
        return;
    end if;

    if p_ladder_id is not null then
        select p.display_name into v_taken
          from public.doubles_team_members tm
          join public.profiles p on p.id = tm.player_id
         where tm.ladder_id = p_ladder_id
           and tm.player_id in (player_a, player_b)
           and tm.status in ('invited', 'accepted')
         order by case when tm.player_id = player_b then 0 else 1 end
         limit 1;

        if v_taken is not null then
            return query select false, format(
                '%s is already on a team in this ladder for this season.',
                coalesce(v_taken, 'That player')
            )::text;
            return;
        end if;
    end if;

    if public.doubles_bracket_of(player_a) = 'adult' then

        -- REQ-E3: unrated players (no NTRP, or "not sure yet") can't join a
        -- competitive ladder until they rate themselves.
        if a.ntrp is null or a.ntrp_source = 'pending' then
            return query select false, format(
                '%s needs to rate themselves before joining a competitive ladder.',
                coalesce(a.display_name, 'This player'))::text;
            return;
        end if;
        if b.ntrp is null or b.ntrp_source = 'pending' then
            return query select false, format(
                '%s hasn''t rated themselves yet, so they can''t join a competitive ladder.',
                coalesce(b.display_name, 'That player'))::text;
            return;
        end if;

        if abs(a.ntrp - b.ntrp) > 0.5 then
            return query select false, format(
                'Partners must be within 0.5 NTRP of each other. These ratings are %s and %s (a %s spread).',
                trim(to_char(a.ntrp, '9.9')),
                trim(to_char(b.ntrp, '9.9')),
                trim(to_char(abs(a.ntrp - b.ntrp), '9.9'))
            )::text;
            return;
        end if;

        return query select true, null::text;
        return;
    end if;

    return query select false,
        'Junior competitive doubles is not open yet.'::text;
end;
$function$;

commit;
