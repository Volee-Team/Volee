-- Flex match alerts printed the time in UTC ("Wed 12 Aug at 12:12am" for an
-- evening match). Format it in each recipient's time zone instead: the one
-- saved with their Flex settings, else Eastern.

begin;

create or replace function public.doubles_notify_on_flex_request()
returns trigger
language plpgsql
security definer
set search_path to 'public', 'pg_temp'
as $function$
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
          and (new.filter_gender = 'Mixed' or p.gender = new.filter_gender)
          -- blocks, both directions
          and not exists (
              select 1 from public.blocks b
               where (b.blocker_id = p.id and b.blocked_id = new.created_by)
                  or (b.blocker_id = new.created_by and b.blocked_id = p.id))
          -- REQ-E12: the recipient's own alert preferences
          and public.doubles_flex_wants(p.id, new)
        limit FAN_OUT_CAP
    loop
        -- In the recipient's time zone (their Flex settings, else Eastern);
        -- the database runs on UTC, which put evening matches at "12:12am".
        v_when := to_char(new.scheduled_for at time zone coalesce(
                      (select nullif(tz, '') from public.doubles_flex_prefs where player_id = r.id),
                      'America/New_York'),
                  'Dy DD Mon at FMHH12:MIam');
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
$function$;

commit;
