-- Invite codes become private: moved from profiles to a table only the
-- invite_* functions can read.
--
-- Why: claiming someone's invite code makes you their accepted friend,
-- which unlocks DMs. The code sat in profiles.invite_code, and any signed-in
-- player who could see a profile could read it, so "knowing the code" was
-- not consent (the 2026-11-18 audit limited claims to new accounts as a
-- stopgap). HANDOFF.md listed the move as an open item.
--
-- What stays the same: every player still gets a code when their profile is
-- created; the app reads its own through invite_status / invite_record; a
-- new account claims one with invite_claim. Existing codes are copied over
-- unchanged, so codes already shared keep working.
-- Probe: tests/sql/invite_codes_private.sql.

-- One transaction: the copy, the function swap and the column drop land
-- together or not at all (the CLI runs a file statement by statement).
begin;

create table public.invite_codes (
    user_id    uuid primary key references auth.users(id) on delete cascade,
    code       text not null unique,
    created_at timestamptz not null default now()
);
alter table public.invite_codes enable row level security;
-- No policies and no client grants: only the SECURITY DEFINER invite_*
-- functions (owned by postgres) read or write it.
revoke all on public.invite_codes from public, anon, authenticated;

-- Hold off new profiles until the end, so none gets a code on the old
-- column after the copy and loses it when the column goes.
lock table public.profiles in share row exclusive mode;

insert into public.invite_codes (user_id, code)
select id, invite_code from public.profiles where invite_code is not null;

create or replace function public.generate_invite_code() returns text
    language plpgsql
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
        exit when not exists (select 1 from public.invite_codes where code = v_code);
    end loop;
    return v_code;
end;
$$;

-- Every new profile gets a code, now in invite_codes (after the profile
-- row exists). SECURITY DEFINER because clients can't write invite_codes.
drop trigger if exists profiles_set_invite_code_trg on public.profiles;
create or replace function public.profiles_set_invite_code() returns trigger
    language plpgsql security definer
    set search_path to 'public', 'pg_temp'
    as $$
begin
    insert into public.invite_codes (user_id, code)
    values (new.id, public.generate_invite_code())
    on conflict (user_id) do nothing;
    return null;
end;
$$;
create trigger profiles_set_invite_code_trg after insert on public.profiles
    for each row execute function public.profiles_set_invite_code();

create or replace function public.invite_claim(p_code text) returns jsonb
    language plpgsql security definer
    set search_path to 'public', 'pg_temp'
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

    select p.id, p.display_name into v_inviter
      from public.invite_codes c join public.profiles p on p.id = c.user_id
     where c.code = v_code and not coalesce(p.is_hidden, false);
    if v_inviter.id is null then
        raise exception 'That invite code doesn''t match anyone.' using errcode = 'check_violation';
    end if;
    if v_inviter.id = v_caller then
        raise exception 'That''s your own code.' using errcode = 'check_violation';
    end if;

    -- Audit 2026-11-18: only brand-new accounts can claim (the app claims
    -- right after sign-up), and never across a block. Kept now that codes are
    -- private: a code can still be forwarded past the person it was sent to.
    if (select created_at from auth.users where id = v_caller) < now() - interval '7 days' then
        raise exception 'Invite codes are for new accounts.' using errcode = '42501';
    end if;
    if exists (select 1 from public.blocks
                where (blocker_id = v_inviter.id and blocked_id = v_caller)
                   or (blocker_id = v_caller and blocked_id = v_inviter.id)) then
        raise exception 'That invite code doesn''t match anyone.' using errcode = 'check_violation';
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

create or replace function public.invite_record(p_contacts jsonb default '[]'::jsonb) returns jsonb
    language plpgsql security definer
    set search_path to 'public', 'pg_temp'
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
    select code into v_code from public.invite_codes where user_id = v_caller;
    if v_code is null and exists (select 1 from public.profiles where id = v_caller) then
        insert into public.invite_codes (user_id, code)
        values (v_caller, public.generate_invite_code())
        on conflict (user_id) do nothing;
        select code into v_code from public.invite_codes where user_id = v_caller;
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

create or replace function public.invite_status() returns jsonb
    language sql stable security definer
    set search_path to 'public', 'pg_temp'
    as $$
    select jsonb_build_object(
        'code', (select code from public.invite_codes where user_id = auth.uid()),
        'message', public.invite_message((select code from public.invite_codes where user_id = auth.uid())),
        'invites', coalesce((select jsonb_agg(jsonb_build_object(
                        'id', i.id, 'name', i.contact_name, 'last4', i.phone_last4,
                        'sent_at', i.created_at) order by i.created_at desc)
                    from public.friend_invites i where i.inviter_id = auth.uid()), '[]'::jsonb),
        'joined', coalesce((select jsonb_agg(jsonb_build_object(
                        'id', p.id, 'name', p.display_name, 'joined_at', k.created_at) order by k.created_at desc)
                    from public.invite_claims k join public.profiles p on p.id = k.claimant_id
                   where k.inviter_id = auth.uid()), '[]'::jsonb));
$$;

-- Trigger functions are never called directly, and generate_invite_code now
-- reads a table clients can't: only the invite_* functions use either.
revoke execute on function public.profiles_set_invite_code() from public, anon, authenticated;
revoke execute on function public.generate_invite_code() from public, anon, authenticated;

-- The column goes last, after every reader has moved (its unique index goes with it).
alter table public.profiles drop column invite_code;

-- Personal contact details stay out of the schema (the repo is public).
comment on table public.doubles_admin_alerts is
    'Things a human must look at. sandbagger_review fires at five weighted flags in a season (REQ-SB2). No SMS sender exists yet, so an admin reads this table.';

commit;
