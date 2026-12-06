-- 2026_09_09_doubles_score_rules.sql
--
-- REQ-M1 / REQ-M3, John 2026-09-09: "Score entry has no tennis-rule bounds
-- and never captures 7-6 set tiebreak points. Fix this."
--
-- doubles_report_score accepted any two unequal numbers as a set: 60-4,
-- 1-0, 6-5. This version checks each set against the standard format the
-- PRD names and the app's own sheet promises:
--
--   * a set is won 6-0 … 6-4, 7-5, or 7-6;
--   * a 7-6 set MUST carry tiebreak points, won 7+ by two clear;
--   * any other score must NOT carry tiebreak points;
--   * the deciding third "set" is a 10-point match tiebreak, won 10+ by two
--     clear -- or, if the teams played a full third set, a normal set;
--   * a third set only exists when the first two are split;
--   * two sets means one side won both.
--
-- Errors name the set and the rule so the sheet can show them verbatim.
-- The app mirrors the same rules client-side so the typical mistake is
-- caught before the round trip; the server stays the authority.

create or replace function public.doubles_report_score(
    p_challenge_id       uuid,
    p_sets               jsonb default null,
    p_default_reason     text  default null,
    p_defaulting_team_id uuid  default null
)
returns uuid
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
    v_caller     uuid := auth.uid();
    v_c          record;
    v_match      uuid;
    v_set        jsonb;
    v_n          int := 0;
    v_cg         int;
    v_dg         int;
    v_ctb        int;
    v_dtb        int;
    v_is_mtb     boolean;
    v_hi         int;
    v_lo         int;
    v_hi_tb      int;
    v_lo_tb      int;
    v_challenger_sets int := 0;
    v_challenged_sets int := 0;
    v_winner     uuid;
    v_total      int;
begin
    if v_caller is null then
        raise exception 'You must be signed in.' using errcode = '42501';
    end if;

    select * into v_c from public.doubles_challenges where id = p_challenge_id;
    if v_c.id is null then
        raise exception 'That challenge no longer exists.' using errcode = 'check_violation';
    end if;

    if not (public.doubles_is_team_member(v_c.challenger_team_id, v_caller)
         or public.doubles_is_team_member(v_c.challenged_team_id, v_caller)) then
        raise exception 'That match does not involve your team.' using errcode = '42501';
    end if;

    if v_c.match_kind = 'flex' then
        raise exception 'Flex matches do not need a score.'
            using errcode = 'check_violation';
    end if;

    if v_c.state not in ('accepted', 'scheduled', 'played') then
        raise exception 'That match is not ready to be scored.'
            using errcode = 'check_violation';
    end if;

    if exists (select 1 from public.doubles_matches where challenge_id = p_challenge_id) then
        raise exception 'A score has already been reported for this match.'
            using errcode = 'unique_violation';
    end if;

    -- ---- Default path (REQ-M2) -------------------------------------------
    if p_default_reason is not null then
        if p_defaulting_team_id not in (v_c.challenger_team_id, v_c.challenged_team_id) then
            raise exception 'The defaulting team must be one of the two teams.'
                using errcode = 'check_violation';
        end if;
        v_winner := case when p_defaulting_team_id = v_c.challenger_team_id
                         then v_c.challenged_team_id else v_c.challenger_team_id end;

        insert into public.doubles_matches
            (challenge_id, ladder_id, winner_team_id, status,
             default_reason, defaulting_team_id, reported_by, reported_at)
        values (p_challenge_id, v_c.ladder_id, v_winner, 'pending_confirm',
                p_default_reason, p_defaulting_team_id, v_caller, now())
        returning id into v_match;

        update public.doubles_challenges
           set state = 'reported', updated_at = now() where id = p_challenge_id;
        return v_match;
    end if;

    -- ---- Scored path (REQ-M1, REQ-M3) ------------------------------------
    if p_sets is null or jsonb_array_length(p_sets) = 0 then
        raise exception 'Enter the set scores.' using errcode = 'check_violation';
    end if;
    v_total := jsonb_array_length(p_sets);
    if v_total > 3 then
        raise exception 'A match is at most 3 sets.' using errcode = 'check_violation';
    end if;
    if v_total < 2 then
        raise exception 'Enter both of the first two sets.' using errcode = 'check_violation';
    end if;

    insert into public.doubles_matches
        (challenge_id, ladder_id, status, reported_by, reported_at)
    values (p_challenge_id, v_c.ladder_id, 'pending_confirm', v_caller, now())
    returning id into v_match;

    for v_set in select * from jsonb_array_elements(p_sets) loop
        v_n := v_n + 1;
        v_cg     := (v_set ->> 'challenger_games')::int;
        v_dg     := (v_set ->> 'challenged_games')::int;
        v_ctb    := (v_set ->> 'challenger_tiebreak')::int;
        v_dtb    := (v_set ->> 'challenged_tiebreak')::int;
        v_is_mtb := coalesce((v_set ->> 'is_match_tiebreak')::boolean, false);

        if v_cg is null or v_dg is null then
            raise exception 'Set % is missing a score.', v_n using errcode = 'check_violation';
        end if;
        if v_cg = v_dg then
            raise exception 'Set % can''t end level.', v_n using errcode = 'check_violation';
        end if;
        if v_is_mtb and v_n <> 3 then
            raise exception 'Only the third set can be a match tiebreak.'
                using errcode = 'check_violation';
        end if;

        v_hi := greatest(v_cg, v_dg);
        v_lo := least(v_cg, v_dg);

        if v_is_mtb then
            -- REQ-M1: 10-point match tiebreak, by two clear.
            if v_hi < 10 or v_hi - v_lo < 2 then
                raise exception 'A match tiebreak is won with 10 or more points, two clear (you entered %-%).',
                    v_hi, v_lo using errcode = 'check_violation';
            end if;
            if v_ctb is not null or v_dtb is not null then
                raise exception 'A match tiebreak has no separate tiebreak score.'
                    using errcode = 'check_violation';
            end if;
        else
            if not ((v_hi = 6 and v_lo <= 4) or (v_hi = 7 and v_lo in (5, 6))) then
                raise exception 'Set % isn''t a valid set score (%-%). A set is won 6-0 to 6-4, 7-5, or 7-6.',
                    v_n, v_hi, v_lo using errcode = 'check_violation';
            end if;
            if v_hi = 7 and v_lo = 6 then
                if v_ctb is null or v_dtb is null then
                    raise exception 'Set % went to a tiebreak — enter the tiebreak points.', v_n
                        using errcode = 'check_violation';
                end if;
                -- The side with 7 games must have won the tiebreak.
                v_hi_tb := case when v_cg > v_dg then v_ctb else v_dtb end;
                v_lo_tb := case when v_cg > v_dg then v_dtb else v_ctb end;
                if v_hi_tb < 7 or v_hi_tb - v_lo_tb < 2 then
                    raise exception 'Set % tiebreak: the winner needs 7 or more points, two clear (you entered %-%).',
                        v_n, v_hi_tb, v_lo_tb using errcode = 'check_violation';
                end if;
            elsif v_ctb is not null or v_dtb is not null then
                raise exception 'Set % wasn''t 7-6, so it has no tiebreak points.', v_n
                    using errcode = 'check_violation';
            end if;
        end if;

        insert into public.doubles_match_sets
            (match_id, set_number, challenger_games, challenged_games,
             challenger_tiebreak, challenged_tiebreak, is_match_tiebreak)
        values (v_match, v_n, v_cg, v_dg, v_ctb, v_dtb, v_is_mtb);

        if v_cg > v_dg then v_challenger_sets := v_challenger_sets + 1;
                       else v_challenged_sets := v_challenged_sets + 1; end if;

        -- After two sets: either it's over (2-0) and there must be no third,
        -- or it's split and there must be one.
        if v_n = 2 then
            if v_challenger_sets <> v_challenged_sets and v_total = 3 then
                raise exception 'Someone already won in two sets, so there''s no third set.'
                    using errcode = 'check_violation';
            end if;
            if v_challenger_sets = v_challenged_sets and v_total = 2 then
                raise exception 'Sets are split — enter the deciding tiebreak.'
                    using errcode = 'check_violation';
            end if;
        end if;
    end loop;

    if v_challenger_sets = v_challenged_sets then
        raise exception 'A match cannot end level — check the set scores.'
            using errcode = 'check_violation';
    end if;

    v_winner := case when v_challenger_sets > v_challenged_sets
                     then v_c.challenger_team_id else v_c.challenged_team_id end;

    update public.doubles_matches set winner_team_id = v_winner where id = v_match;
    update public.doubles_challenges
       set state = 'reported', updated_at = now() where id = p_challenge_id;

    return v_match;
end;
$$;

comment on function public.doubles_report_score(uuid, jsonb, text, uuid) is
    'REQ-M1/M2/M3: report a doubles result. Sets validated against the standard format (6-x, 7-5, 7-6 with tiebreak points; 10-point match tiebreak). Winner is DERIVED from the set rows. Defaults record no sets (PRD Q6).';
