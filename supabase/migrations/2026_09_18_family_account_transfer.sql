-- 2026_09_18_family_account_transfer.sql
--
-- Defect 03, second half (Kat 07/28; Thomas 2026-09-15): a family member who
-- turns 18 CONVERTS to their own account -- profile, record, friends and
-- match history intact. "The parent confirms the transfer by entering the
-- kid's email address; they log in with the new email and accept ownership."
--
-- THE FLOW
--   1. Owner: Settings -> Family -> the member -> "Give them their own
--      account", enters the member's real email. The family_transfer edge
--      function (service role) swaps the login email from the synthetic
--      <username>@kid.volee.local to that address, records the transfer
--      here, and sends a password-reset email to it.
--   2. Member: opens the reset email, sets a password, signs in. The app
--      sees family_transfer_pending() and shows "This account is now yours".
--   3. Accept: family_transfer_accept() removes them from the family. If
--      they are 18+ with a junior identity, the same call converts them to
--      an adult: NTRP (they pick it), Boys/Girls -> Mens/Womens, tier and
--      age group cleared, rating reseeded from the NTRP. Owner is notified.
--   Until step 3 nothing about the family changes and the owner can cancel
--   (the edge function puts the old login email back).
--
-- Only offered from 30 days before the 18th birthday. A younger child can't
-- be detached from their family.

begin;

create table if not exists public.family_transfers (
    id           uuid primary key default gen_random_uuid(),
    family_id    uuid not null references public.family_groups(id) on delete cascade,
    kid_id       uuid not null references public.profiles(id) on delete cascade,
    owner_id     uuid not null references public.profiles(id) on delete cascade,
    new_email    text not null,
    old_email    text not null,
    status       text not null default 'pending'
                     check (status in ('pending', 'completed', 'cancelled')),
    created_at   timestamptz not null default now(),
    settled_at   timestamptz
);
create unique index if not exists family_transfers_one_pending
    on public.family_transfers (kid_id) where status = 'pending';

alter table public.family_transfers enable row level security;
revoke all on public.family_transfers from public, anon, authenticated;

-- Notification kinds.
do $$
declare def text;
begin
    select pg_get_constraintdef(oid) into def
      from pg_constraint where conname = 'doubles_notifications_kind_check';
    if position('family_transfer' in def) > 0 then return; end if;
    def := replace(def, '''family_kid_turning_18''::text',
                        '''family_kid_turning_18''::text, ''family_transfer''::text');
    execute 'alter table public.doubles_notifications drop constraint doubles_notifications_kind_check';
    execute 'alter table public.doubles_notifications add constraint doubles_notifications_kind_check ' || def;
end $$;

-- Is this member old enough to be handed their account? 30 days before 18.
create or replace function public.family_member_transferable(p_kid uuid)
returns boolean
language sql
stable
security definer
set search_path = public, pg_temp
as $$
    select coalesce((select date_of_birth <= (current_date + interval '30 days' - interval '18 years')::date
                       from public.profiles where id = p_kid), false);
$$;
revoke all on function public.family_member_transferable(uuid) from public, anon;
grant execute on function public.family_member_transferable(uuid) to authenticated;

-- Owner's view: which of my members can be transferred, and what's pending.
create or replace function public.family_transfer_overview()
returns jsonb
language sql
stable
security definer
set search_path = public, pg_temp
as $$
    select coalesce(jsonb_agg(jsonb_build_object(
        'member_id', fm.id,
        'kid_id', fm.user_id,
        'transferable', public.family_member_transferable(fm.user_id),
        'pending_id', t.id,
        'pending_email', t.new_email)), '[]'::jsonb)
      from public.family_groups fg
      join public.family_members fm on fm.family_id = fg.id and fm.role = 'kid'
      left join public.family_transfers t on t.kid_id = fm.user_id and t.status = 'pending'
     where fg.owner_id = auth.uid();
$$;
revoke all on function public.family_transfer_overview() from public, anon;
grant execute on function public.family_transfer_overview() to authenticated;

-- Member's view: do I have an account waiting to be accepted?
create or replace function public.family_transfer_pending()
returns jsonb
language sql
stable
security definer
set search_path = public, pg_temp
as $$
    select (select jsonb_build_object(
                'id', t.id,
                'owner_name', po.display_name,
                'needs_ntrp', (p.ntrp is null
                               and p.date_of_birth is not null
                               and p.date_of_birth <= (current_date - interval '18 years')::date),
                'display_name', p.display_name)
              from public.family_transfers t
              join public.profiles p  on p.id  = t.kid_id
              left join public.profiles po on po.id = t.owner_id
             where t.kid_id = auth.uid() and t.status = 'pending'
             limit 1);
$$;
revoke all on function public.family_transfer_pending() from public, anon;
grant execute on function public.family_transfer_pending() to authenticated;

create or replace function public.family_transfer_accept(p_ntrp numeric default null)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
    v_caller uuid := auth.uid();
    t        record;
    p        record;
    v_adult  boolean;
begin
    if v_caller is null then
        raise exception 'You must be signed in.' using errcode = '42501';
    end if;
    select * into t from public.family_transfers
     where kid_id = v_caller and status = 'pending' limit 1;
    if t.id is null then
        raise exception 'There''s no account transfer waiting for you.' using errcode = 'check_violation';
    end if;
    select * into p from public.profiles where id = v_caller;
    v_adult := p.date_of_birth is not null
           and p.date_of_birth <= (current_date - interval '18 years')::date;

    -- Junior identity on an adult: convert. NTRP is theirs to pick.
    if v_adult and p.ntrp is null then
        if p_ntrp is null or p_ntrp not in (2.0, 2.5, 3.0, 3.5, 4.0, 4.5, 5.0) then
            raise exception 'Pick your NTRP level to finish.' using errcode = 'check_violation';
        end if;
        update public.profiles
           set ntrp = p_ntrp,
               ntrp_source = 'self_rated',
               tier = null,
               age_group = null,
               rating = round(p_ntrp * 100)::int,
               rating_deviation = 350,
               gender = case gender when 'Boys' then 'Mens' when 'Girls' then 'Womens' else gender end,
               updated_at = now()
         where id = v_caller;
    end if;

    delete from public.family_members where user_id = v_caller and family_id = t.family_id and role = 'kid';
    update public.family_transfers set status = 'completed', settled_at = now() where id = t.id;

    perform public.doubles_notify(t.owner_id, 'family_transfer',
        coalesce(p.display_name, 'Your family member') || ' has their own account',
        'They accepted the transfer. Their profile, record and friends went with them, and they''re no longer on your family plan.',
        jsonb_build_object('type', 'family', 'kidId', v_caller), false);

    return jsonb_build_object('converted_to_adult', v_adult and p.ntrp is null);
end;
$$;
revoke all on function public.family_transfer_accept(numeric) from public, anon;
grant execute on function public.family_transfer_accept(numeric) to authenticated;

commit;

-- Service-role helper for the edge function: is this login email in use?
create or replace function public.auth_email_taken(p_email text)
returns boolean
language sql
stable
security definer
set search_path = public, pg_temp
as $$
    select exists (select 1 from auth.users where lower(email) = lower(p_email));
$$;
revoke all on function public.auth_email_taken(text) from public, anon, authenticated;
grant execute on function public.auth_email_taken(text) to service_role;
