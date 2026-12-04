-- Security audit 2026-11-18 (deferred unit, final-clean critic):
-- doubles_flex_prefs is written directly by each player (policy
-- doubles_flex_prefs_own). Two of its fields are read inside OTHER players'
-- flex-request transactions:
--   * tz is free text applied with AT TIME ZONE in the fan-out trigger and in
--     doubles_flex_wants; an invalid zone raises and aborts the host's insert,
--     so one bad row could block every matching flex request in a bracket.
--   * radius_miles (1-500) decides who gets alerted, so tiny radii could be
--     used to locate a host. The app only offers 10 / 25 / 50 / Any.
-- Sanitize on write (never raise, so the app's save keeps working):
-- unknown zones fall back to America/New_York, radius snaps to 10/25/50.

begin;

create or replace function public.doubles_flex_prefs_sanitize()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
    if new.tz is null or new.tz = ''
       or not exists (select 1 from pg_catalog.pg_timezone_names where name = new.tz) then
        new.tz := 'America/New_York';
    end if;
    if new.radius_miles is not null then
        new.radius_miles := case
            when new.radius_miles <= 17 then 10
            when new.radius_miles <= 37 then 25
            else 50
        end;
    end if;
    return new;
end;
$$;

drop trigger if exists doubles_flex_prefs_sanitize_trg on public.doubles_flex_prefs;
create trigger doubles_flex_prefs_sanitize_trg
    before insert or update on public.doubles_flex_prefs
    for each row execute function public.doubles_flex_prefs_sanitize();

-- Bring any existing rows in line.
update public.doubles_flex_prefs set tz = tz, radius_miles = radius_miles;

commit;
