-- Security audit 2026-11-18: family_transfer_accept left the former
-- manager's sessions alive on the handed-over account (project sessions never
-- expire). Built from the live definition (2026_09_25 + the 2026_09_30 NTRP
-- rewrite) with one addition: revoke every other session on accept.

begin;

CREATE OR REPLACE FUNCTION public.family_transfer_accept(p_ntrp numeric DEFAULT NULL::numeric)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare
    v_caller uuid := auth.uid();
    t        record;
    p        record;
    v_due    boolean;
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
    v_due := profile_adult_transition_due(p.date_of_birth, p.tier, p.ntrp, p.is_managing_parent);

    delete from public.family_members where user_id = v_caller and family_id = t.family_id and role = 'kid';
    update public.family_transfers set status = 'completed', settled_at = now() where id = t.id;
    -- Audit 2026-11-18: the account is now the member's own. End every other
    -- session on it (e.g. ones the former manager minted with family_switch
    -- while the transfer was pending); sessions never expire on this project.
    -- Refresh tokens are removed with their sessions (FK on delete cascade).
    delete from auth.sessions
     where user_id = v_caller
       and id is distinct from nullif(nullif(current_setting('request.jwt.claims', true), '')::jsonb ->> 'session_id', '')::uuid;

    -- Their junior season is over: move up now. Otherwise they stay junior
    -- and the app asks for their level when the season ends.
    if v_due then
        perform public.complete_adult_transition(p_ntrp);
    end if;

    perform public.doubles_notify(t.owner_id, 'family_transfer',
        coalesce(p.display_name, 'Your family member') || ' has their own account',
        'They accepted the transfer. Their profile, record and friends went with them, and they''re no longer on your family plan.',
        jsonb_build_object('type', 'family', 'kidId', v_caller), false);

    return jsonb_build_object('converted_to_adult', v_due);
end;
$function$;

commit;
