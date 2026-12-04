-- 2026_09_15_family_kid_turning_18.sql
--
-- Defect 03, second half (Kat 07/28, Thomas 2026-09-15): "IF an existing
-- member is registered as a minor and becomes 18 after account set, the
-- primary account owner should receive a notification that 30 days post
-- DOB that member will be deactivated or convert to their own account."
-- Decision: CONVERT, never deactivate. The transfer itself (parent enters
-- the kid's email, kid signs in and accepts ownership) is a separate build;
-- this is the alert half, so the parent hears about it in time.
--
-- Daily job: for every family member in role 'kid' whose 18th birthday is
-- within the next 30 days or has passed in the last year, notify the family
-- owner once (idempotent on kid + kind). Kids whose 18th birthday is more
-- than a year gone are NOT alerted -- those are the adults who were pushed
-- through the kid flow before defect 07 was fixed, and "your kid turned 18
-- in 1997" is not a useful message. They need a data fix, listed for John.
--
-- GATED: runs only while app_settings.kid_age_alerts = 'on' (default off),
-- so no parent is told about a transfer flow that doesn't exist yet. Flip
-- it in Settings → Admin (or admin_set_setting) when the transfer ships.

begin;

insert into public.app_settings (key, value) values ('kid_age_alerts', 'off')
on conflict (key) do nothing;

do $$
declare def text;
begin
    select pg_get_constraintdef(oid) into def
      from pg_constraint where conname = 'doubles_notifications_kind_check';
    if position('family_kid_turning_18' in def) > 0 then return; end if;
    def := replace(def, '''invite_claimed''::text',
                        '''invite_claimed''::text, ''family_kid_turning_18''::text');
    execute 'alter table public.doubles_notifications drop constraint doubles_notifications_kind_check';
    execute 'alter table public.doubles_notifications add constraint doubles_notifications_kind_check ' || def;
end $$;

create or replace function public.family_notify_kids_turning_18()
returns integer
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
    r     record;
    n     int := 0;
    v_when date;
    v_body text;
begin
    if coalesce((select value from public.app_settings where key = 'kid_age_alerts'), 'off') <> 'on' then
        return 0;
    end if;

    for r in
        select fm.user_id as kid_id, p.display_name as kid_name, p.date_of_birth,
               fg.owner_id,
               (p.date_of_birth + interval '18 years')::date as turns18
          from public.family_members fm
          join public.family_groups fg on fg.id = fm.family_id
          join public.profiles p on p.id = fm.user_id
         where fm.role = 'kid'
           and p.date_of_birth is not null
           and (p.date_of_birth + interval '18 years')::date
               between current_date - interval '365 days' and current_date + interval '30 days'
           and fg.owner_id <> fm.user_id
           and not exists (
               select 1 from public.doubles_notifications dn
                where dn.recipient_id = fg.owner_id
                  and dn.kind = 'family_kid_turning_18'
                  and dn.payload ->> 'kidId' = fm.user_id::text)
    loop
        v_when := r.turns18;
        v_body := case
            when v_when > current_date then
                coalesce(r.kid_name, 'A member of your family') || ' turns 18 on '
                || to_char(v_when, 'Mon DD') || '. After that they''ll need their own Volee account. '
                || 'We''ll help you move their profile, record and friends over — nothing is lost.'
            else
                coalesce(r.kid_name, 'A member of your family') || ' turned 18 on '
                || to_char(v_when, 'Mon DD') || ' and will need their own Volee account. '
                || 'We''ll help you move their profile, record and friends over — nothing is lost.'
        end;
        perform public.doubles_notify(r.owner_id, 'family_kid_turning_18',
            coalesce(r.kid_name, 'A family member') || ' is turning 18',
            v_body,
            jsonb_build_object('type', 'family', 'kidId', r.kid_id, 'turns18', v_when),
            false);
        n := n + 1;
    end loop;
    return n;
end;
$$;

comment on function public.family_notify_kids_turning_18() is
    'Defect 03b: tell the family owner once when a kid member is within 30 days of 18 (or turned 18 in the last year). Gated on app_settings.kid_age_alerts = on.';

revoke all on function public.family_notify_kids_turning_18() from public, anon, authenticated;

-- Admin preview: who WOULD be alerted, without sending.
create or replace function public.admin_kids_turning_18()
returns jsonb
language sql
stable
security definer
set search_path = public, pg_temp
as $$
    select case when public.app_is_admin() then coalesce((
        select jsonb_agg(jsonb_build_object(
            'kid', p.display_name, 'dob', p.date_of_birth,
            'turns18', (p.date_of_birth + interval '18 years')::date,
            'owner', po.display_name,
            'bucket', case
                when (p.date_of_birth + interval '18 years')::date > current_date + interval '30 days' then 'later'
                when (p.date_of_birth + interval '18 years')::date >= current_date - interval '365 days' then 'alert'
                else 'legacy_adult' end)
            order by p.date_of_birth desc)
          from public.family_members fm
          join public.family_groups fg on fg.id = fm.family_id
          join public.profiles p  on p.id = fm.user_id
          left join public.profiles po on po.id = fg.owner_id
         where fm.role = 'kid' and p.date_of_birth is not null
           and (p.date_of_birth + interval '18 years')::date <= current_date + interval '60 days'
    ), '[]'::jsonb) else null end;
$$;
revoke all on function public.admin_kids_turning_18() from public, anon;
grant execute on function public.admin_kids_turning_18() to authenticated;

commit;

select cron.unschedule('family_kids_turning_18')
 where exists (select 1 from cron.job where jobname = 'family_kids_turning_18');
select cron.schedule('family_kids_turning_18', '30 9 * * *', $$select public.family_notify_kids_turning_18();$$);
