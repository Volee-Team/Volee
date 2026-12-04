-- Security audit 2026-11-18 (medium): invite_claim-code-exposed-via-profiles-select-consent-bypass
--
-- invite_code sits on profiles, whose SELECT policy is row-level, so any
-- same-bracket player can read another's code and call invite_claim to force
-- an accepted friendship (even after being blocked). Claims are now limited
-- to accounts created in the last 7 days (the app claims right after
-- sign-up) and refused when either side has blocked the other.
-- Follow-up (not done here, it touches the client's select('*') reads):
-- move invite_code into a private table.

begin;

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

    -- Audit 2026-11-18: codes are readable by same-bracket peers via profiles,
    -- so knowing one is not consent. Only brand-new accounts can claim
    -- (the app claims right after sign-up), and never across a block.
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
revoke all on function public.invite_claim(text) from public, anon;
grant execute on function public.invite_claim(text) to authenticated;

commit;
