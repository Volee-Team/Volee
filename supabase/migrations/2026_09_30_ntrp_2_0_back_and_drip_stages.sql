-- John 2026-09-30:
--   * "Let 2.0s do their thing." 2.0 is a valid pick again (undoes the 2.5
--     floor from 2026_09_30_ntrp_spec_range_and_unplayed_standings.sql; the
--     standings change there stays).
--   * The registration drip (REQ-R3) goes out as push + in-app reminders.
--     Push already fires for every doubles notification; this fixes the
--     stages so all four actually send:
--       1. registration opens
--       2. halfway through registration
--       3. 48 hours before the LAST day to register (end of late
--          registration; it was keyed to the main close, which is also the
--          season start, so the warning came a week early)
--       4. registration closed (never sent before: the drip stopped running
--          once the season left its registration states)
--     Only lifecycle-managed seasons get it, so nothing goes out until a
--     season is launched with doubles_season_launch.

begin;

do $$
declare
    f   text;
    src text;
begin
    foreach f in array array[
        'public.complete_adult_transition(numeric, boolean)',
        'public.rate_myself(numeric)'
    ] loop
        src := pg_get_functiondef(f::regprocedure);
        if position('(2.5, 3.0, 3.5, 4.0, 4.5, 5.0)' in src) = 0 then
            raise exception '% changed shape; update this migration', f;
        end if;
        execute replace(src, '(2.5, 3.0, 3.5, 4.0, 4.5, 5.0)', '(2.0, 2.5, 3.0, 3.5, 4.0, 4.5, 5.0)');
    end loop;
end $$;

create or replace function public.doubles_run_season_drip()
returns integer
language plpgsql
security definer
set search_path to 'public', 'pg_temp'
as $$
declare
    s        record;
    p        record;
    v_stage  text;
    v_title  text;
    v_body   text;
    v_count  int := 0;
    v_mid    date;
begin
    for s in
        select * from public.doubles_seasons
         where lifecycle_managed
           and (state in ('registration_open', 'late_registration')
                -- Stage 4 goes out in the two days after registration ends.
                or (state = 'active'
                    and current_date between late_registration_ends_on + 1
                                         and late_registration_ends_on + 2))
    loop
        v_mid := s.registration_opens_on
               + ((s.registration_closes_on - s.registration_opens_on) / 2);

        if current_date > s.late_registration_ends_on then
            v_stage := 'season_reg_closed';
            v_title := 'Doubles registration has closed';
            v_body  := s.name || ' is under way. Open Volee to get a reminder when the next season opens.';
        elsif s.late_registration_ends_on - current_date <= 2 then
            v_stage := 'season_reg_closing';
            v_title := '48 hours left to register';
            v_body  := s.name || ' stops taking new teams on ' ||
                       to_char(s.late_registration_ends_on, 'FMMon FMDD') || '. Register now to play this season.';
        elsif current_date >= v_mid then
            v_stage := 'season_reg_midpoint';
            v_title := 'Still looking for a partner?';
            v_body  := 'Registration for ' || s.name || ' is open until ' ||
                       to_char(s.late_registration_ends_on, 'FMMon FMDD') ||
                       '. Invite a friend or pick someone near your level.';
        else
            v_stage := 'season_reg_open';
            v_title := 'Doubles registration is open';
            v_body  := s.name || ' starts ' || to_char(s.starts_on, 'FMMon FMDD') ||
                       '. Grab a partner and register. It''s free.';
        end if;

        for p in
            select pr.id
            from public.profiles pr
            where coalesce(pr.is_managing_parent, false) = false
              and public.doubles_bracket_of(pr.id) = s.bracket     -- 🚨 wall
              and pr.ntrp is not null
              -- Not already on a team for this season.
              and not exists (
                  select 1
                    from public.doubles_team_members tm
                    join public.doubles_ladders l on l.id = tm.ladder_id
                   where tm.player_id = pr.id
                     and l.season_id = s.id
                     and tm.status in ('invited', 'accepted'))
              -- Once per stage per season.
              and not exists (
                  select 1 from public.doubles_notifications n
                   where n.recipient_id = pr.id
                     and n.kind = v_stage
                     and n.payload ->> 'seasonId' = s.id::text)
        loop
            if public.doubles_notify(p.id, v_stage, v_title, v_body,
                   jsonb_build_object('type', 'season', 'seasonId', s.id), true) is not null
            then
                v_count := v_count + 1;
            end if;
        end loop;
    end loop;

    return v_count;
end;
$$;

-- The daily tick only ran the drip while a managed season was in a
-- registration state, so stage 4 could never fire. Let the drip decide.
do $$
declare
    src text := pg_get_functiondef('public.doubles_season_tick()'::regprocedure);
    old text := 'where lifecycle_managed and state in (''registration_open'',''late_registration'')) then';
    new text := 'where lifecycle_managed and state in (''registration_open'',''late_registration'',''active'')) then';
begin
    if position(old in src) = 0 then
        raise exception 'doubles_season_tick changed shape; update this migration';
    end if;
    execute replace(src, old, new);
end $$;

commit;
