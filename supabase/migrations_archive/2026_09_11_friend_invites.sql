-- 2026_09_11_friend_invites.sql
--
-- REQ-E6(b) / Kat D6 / Tara 2026-09-11: invite people who aren't on Volee
-- yet, from your phone contacts, with a message that links you up when they
-- arrive.
--
-- HOW THE LOOP CLOSES
--   We don't collect phone numbers and iOS won't hand a fresh install the
--   link it was opened from, so the invite carries a CODE. Every profile has
--   one (profiles.invite_code, six unambiguous characters). Signup has an
--   optional "invite code" field; claiming it makes the two of you friends
--   on the spot and tells the inviter, who can then add the newcomer to a
--   doubles team through the normal friends-only picker.
--
-- WHAT WE STORE ABOUT A CONTACT
--   The name the inviter picked and a one-way hash of the digits, plus the
--   last four for display. Never the number itself. It's enough to show
--   "you invited Sam (…4417) on Tue" and to stop double-counting the same
--   person; it is not a contacts upload.
--
-- APP STORE LINK
--   app_settings.app_store_url. Empty until John pastes the store link; the
--   message then says "search for Volee on the App Store" instead.

begin;

-- 1. Invite codes on profiles --------------------------------------------

create or replace function public.generate_invite_code()
returns text
language plpgsql
volatile
as $$
declare
    -- No 0/O/1/I so a code read aloud or typed from a text isn't ambiguous.
    alphabet constant text := 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
    v_code text;
begin
    loop
        v_code := '';
        for i in 1..6 loop
            v_code := v_code || substr(alphabet, 1 + floor(random() * length(alphabet))::int, 1);
        end loop;
        exit when not exists (select 1 from public.profiles where invite_code = v_code);
    end loop;
    return v_code;
end;
$$;

alter table public.profiles add column if not exists invite_code text;
create unique index if not exists profiles_invite_code_key on public.profiles (invite_code);

update public.profiles set invite_code = public.generate_invite_code() where invite_code is null;

create or replace function public.profiles_set_invite_code()
returns trigger
language plpgsql
as $$
begin
    if new.invite_code is null then
        new.invite_code := public.generate_invite_code();
    end if;
    return new;
end;
$$;

drop trigger if exists profiles_set_invite_code_trg on public.profiles;
create trigger profiles_set_invite_code_trg
    before insert on public.profiles
    for each row execute function public.profiles_set_invite_code();

-- Codes are readable by their owner through the normal profile read; the
-- RPCs below never expose someone else's code.

-- 2. App settings ----------------------------------------------------------

create table if not exists public.app_settings (
    key        text primary key,
    value      text not null default '',
    updated_at timestamptz not null default now()
);
alter table public.app_settings enable row level security;
revoke all on public.app_settings from public, anon, authenticated;
insert into public.app_settings (key, value) values ('app_store_url', 'https://apps.apple.com/us/app/volee-app/id6762168017')
on conflict (key) do nothing;

create or replace function public.admin_set_setting(p_key text, p_value text)
returns void
language plpgsql
security definer
set search_path = public, pg_temp
as $$
begin
    perform public.app_require_admin();
    insert into public.app_settings (key, value, updated_at) values (p_key, p_value, now())
    on conflict (key) do update set value = excluded.value, updated_at = now();
end;
$$;
revoke all on function public.admin_set_setting(text, text) from public, anon;
grant execute on function public.admin_set_setting(text, text) to authenticated;

-- 3. Invites and claims ----------------------------------------------------

create table if not exists public.friend_invites (
    id            uuid primary key default gen_random_uuid(),
    inviter_id    uuid not null references public.profiles(id) on delete cascade,
    contact_name  text not null,
    phone_hash    text,
    phone_last4   text,
    created_at    timestamptz not null default now(),
    constraint friend_invites_once unique (inviter_id, phone_hash)
);
create index if not exists friend_invites_inviter_idx on public.friend_invites (inviter_id, created_at desc);

create table if not exists public.invite_claims (
    inviter_id  uuid not null references public.profiles(id) on delete cascade,
    claimant_id uuid not null references public.profiles(id) on delete cascade,
    created_at  timestamptz not null default now(),
    primary key (claimant_id)          -- one inviter per newcomer
);

alter table public.friend_invites enable row level security;
alter table public.invite_claims enable row level security;
revoke all on public.friend_invites from public, anon, authenticated;
revoke all on public.invite_claims from public, anon, authenticated;

-- Notification kind for both sides of a claim. Extends the LIVE constraint
-- rather than restating it, so kinds added by other migrations survive.
do $$
declare def text;
begin
    select pg_get_constraintdef(oid) into def
      from pg_constraint where conname = 'doubles_notifications_kind_check';
    if def is null then
        raise exception 'doubles_notifications_kind_check not found';
    end if;
    if position('invite_claimed' in def) > 0 then return; end if;
    def := replace(def, '''season_reg_closed''::text',
                        '''season_reg_closed''::text, ''invite_claimed''::text');
    execute 'alter table public.doubles_notifications drop constraint doubles_notifications_kind_check';
    execute 'alter table public.doubles_notifications add constraint doubles_notifications_kind_check ' || def;
end $$;

-- The text the inviter sends. Built server-side so the wording and the
-- store link can change without a build.
create or replace function public.invite_message(p_code text)
returns text
language sql
stable
security definer
set search_path = public, pg_temp
as $$
    select 'Hey! I''m on Volee, the tennis ladder app, and I want you as my doubles partner. '
        || case when coalesce((select value from public.app_settings where key = 'app_store_url'), '') <> ''
                then 'Get it here: ' || (select value from public.app_settings where key = 'app_store_url')
                else 'Search for "Volee" on the App Store' end
        || ' and enter my invite code ' || p_code || ' when you sign up so we''re linked as friends.';
$$;
revoke all on function public.invite_message(text) from public, anon, authenticated;

-- Record who I'm inviting; returns my code and the message to send.
-- p_contacts: [{"name": "Sam Ellis", "phone": "+1 (704) 555-4417"}, ...]
create or replace function public.invite_record(p_contacts jsonb default '[]'::jsonb)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
    v_caller uuid := auth.uid();
    v_code   text;
    c        jsonb;
    v_digits text;
    v_n      int := 0;
begin
    if v_caller is null then
        raise exception 'You must be signed in.' using errcode = '42501';
    end if;
    select invite_code into v_code from public.profiles where id = v_caller;
    if v_code is null then
        update public.profiles set invite_code = public.generate_invite_code()
         where id = v_caller returning invite_code into v_code;
    end if;

    for c in select * from jsonb_array_elements(coalesce(p_contacts, '[]'::jsonb)) loop
        v_digits := regexp_replace(coalesce(c ->> 'phone', ''), '[^0-9]', '', 'g');
        if length(v_digits) < 7 then continue; end if;
        insert into public.friend_invites (inviter_id, contact_name, phone_hash, phone_last4)
        values (v_caller,
                left(coalesce(nullif(btrim(c ->> 'name'), ''), 'Friend'), 80),
                encode(sha256(v_digits::bytea), 'hex'),
                right(v_digits, 4))
        on conflict (inviter_id, phone_hash) do update
            set contact_name = excluded.contact_name;
        v_n := v_n + 1;
    end loop;

    return jsonb_build_object('code', v_code,
                              'message', public.invite_message(v_code),
                              'recorded', v_n);
end;
$$;
revoke all on function public.invite_record(jsonb) from public, anon;
grant execute on function public.invite_record(jsonb) to authenticated;

-- What I've sent and who has arrived.
create or replace function public.invite_status()
returns jsonb
language sql
stable
security definer
set search_path = public, pg_temp
as $$
    select jsonb_build_object(
        'code', (select invite_code from public.profiles where id = auth.uid()),
        'message', public.invite_message((select invite_code from public.profiles where id = auth.uid())),
        'invites', coalesce((select jsonb_agg(jsonb_build_object(
                        'id', i.id, 'name', i.contact_name, 'last4', i.phone_last4,
                        'sent_at', i.created_at) order by i.created_at desc)
                    from public.friend_invites i where i.inviter_id = auth.uid()), '[]'::jsonb),
        'joined', coalesce((select jsonb_agg(jsonb_build_object(
                        'id', p.id, 'name', p.display_name, 'joined_at', k.created_at) order by k.created_at desc)
                    from public.invite_claims k join public.profiles p on p.id = k.claimant_id
                   where k.inviter_id = auth.uid()), '[]'::jsonb));
$$;
revoke all on function public.invite_status() from public, anon;
grant execute on function public.invite_status() to authenticated;

-- Claim a code after signup: friends immediately, both told.
create or replace function public.invite_claim(p_code text)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
    v_caller  uuid := auth.uid();
    v_inviter record;
    v_me      record;
    v_code    text := upper(regexp_replace(coalesce(p_code, ''), '[^A-Za-z0-9]', '', 'g'));
begin
    if v_caller is null then
        raise exception 'You must be signed in.' using errcode = '42501';
    end if;
    select id, display_name into v_me from public.profiles where id = v_caller;
    if v_me.id is null then
        raise exception 'Finish setting up your profile first.' using errcode = 'check_violation';
    end if;
    if exists (select 1 from public.invite_claims where claimant_id = v_caller) then
        raise exception 'You''ve already used an invite code.' using errcode = 'unique_violation';
    end if;

    select id, display_name into v_inviter
      from public.profiles where invite_code = v_code and not coalesce(is_hidden, false);
    if v_inviter.id is null then
        raise exception 'That invite code doesn''t match anyone.' using errcode = 'check_violation';
    end if;
    if v_inviter.id = v_caller then
        raise exception 'That''s your own code.' using errcode = 'check_violation';
    end if;

    insert into public.invite_claims (inviter_id, claimant_id) values (v_inviter.id, v_caller);

    -- Friends, both directions covered by one accepted row.
    if exists (select 1 from public.friendships
                where (user_id = v_inviter.id and friend_id = v_caller)
                   or (user_id = v_caller and friend_id = v_inviter.id)) then
        update public.friendships set status = 'accepted'
         where ((user_id = v_inviter.id and friend_id = v_caller)
             or (user_id = v_caller and friend_id = v_inviter.id))
           and status <> 'accepted';
    else
        insert into public.friendships (user_id, friend_id, status)
        values (v_inviter.id, v_caller, 'accepted');
    end if;

    perform public.doubles_notify(v_inviter.id, 'invite_claimed',
        coalesce(v_me.display_name, 'Your friend') || ' joined Volee',
        'They used your invite code, so you''re already friends. Add them to your doubles team from Register for Doubles.',
        jsonb_build_object('type', 'doubles', 'playerId', v_caller), false);
    perform public.doubles_notify(v_caller, 'invite_claimed',
        'You''re friends with ' || coalesce(v_inviter.display_name, 'your inviter'),
        'Your invite code worked. You can be picked for a doubles team as soon as you''re rated.',
        jsonb_build_object('type', 'doubles', 'playerId', v_inviter.id), false);

    return jsonb_build_object('inviter_id', v_inviter.id, 'inviter_name', v_inviter.display_name);
end;
$$;
revoke all on function public.invite_claim(text) from public, anon;
grant execute on function public.invite_claim(text) to authenticated;

commit;

-- 4. Admin read of a setting, so Settings → Admin can show and edit the
-- App Store link without a build.
create or replace function public.admin_get_setting(p_key text)
returns text
language sql
stable
security definer
set search_path = public, pg_temp
as $$
    select case when public.app_is_admin()
                then (select value from public.app_settings where key = p_key)
                else null end;
$$;
revoke all on function public.admin_get_setting(text) from public, anon;
grant execute on function public.admin_get_setting(text) to authenticated;
