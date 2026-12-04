-- admin_dashboard's singles season comes from singles_seasons (admin-set),
-- not the old four-month arithmetic.
do $$
declare src text := pg_get_functiondef('public.admin_dashboard()'::regprocedure);
    a text := '''singles_season'', jsonb_build_object(
            ''starts_on'', singles_season_start(current_date),
            ''ends_on'', (singles_season_start(current_date) + interval ''4 months'')::date,
            ''number'', (select count(*) from generate_series(''2026-03-01''::date, singles_season_start(current_date), interval ''4 months'')))';
begin
    if position(a in src) = 0 then raise exception 'admin_dashboard changed shape'; end if;
    execute replace(src, a, '''singles_season'', current_singles_season()');
end $$;
