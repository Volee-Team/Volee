-- Probe for the drip stages. Push is disabled inside the transaction and everything rolls back.
begin;
alter table public.doubles_notifications disable trigger doubles_push_dispatch_trg;
create temp table _res(step text, ok boolean, detail text);
do $$
declare
  e uuid := (select id from auth.users where email='elena.ruiz@volee.test');
  sid uuid; st text; n int; k text; t text; b text;
  cases text[][] := array[['25','registration_open','season_reg_open'],
                          ['10','registration_open','season_reg_midpoint'],
                          ['-6','late_registration','season_reg_closing'],
                          ['-8','active','season_reg_closed']];
  i int;
begin
  -- Park the tester season out of the way so a managed one can exist.
  update doubles_seasons set registration_opens_on='2025-01-01', registration_closes_on='2025-01-31',
         late_registration_ends_on='2025-02-07', starts_on='2025-01-31', ends_on='2025-05-31', state='archived'
   where not lifecycle_managed;
  for i in 1..4 loop
    delete from doubles_notifications where kind like 'season_reg%';
    delete from doubles_ladders where season_id in (select id from doubles_seasons where lifecycle_managed);
    delete from doubles_seasons where lifecycle_managed;
    perform doubles_season_launch('Probe ' || i, current_date + cases[i][1]::int);
    select id into sid from doubles_seasons where lifecycle_managed;
    update doubles_seasons set state = cases[i][2] where id = sid;
    n := doubles_run_season_drip();
    select kind, title, body into k, t, b from doubles_notifications where recipient_id=e and kind like 'season_reg%';
    insert into _res values (cases[i][3], k = cases[i][3], coalesce(t,'∅') || ' | ' || coalesce(b,'∅') || ' | sent ' || n);
    -- Idempotent
    insert into _res values (cases[i][3] || ' once', doubles_run_season_drip() = 0, null);
  end loop;
  insert into _res values ('tick runs drip for active', pg_get_functiondef('doubles_season_tick()'::regprocedure) like '%''late_registration'',''active'')) then%', null);
  insert into _res values ('2.0 accepted again', pg_get_functiondef('rate_myself(numeric)'::regprocedure) like '%(2.0, 2.5,%', null);
end $$;
select step, ok, detail from _res;
rollback;
