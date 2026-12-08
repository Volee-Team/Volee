-- runs-in: ci
-- new_objects_start_closed.sql
--
-- Rule: a table or function added by a future migration is closed to a
-- signed-out caller until that migration grants it on purpose. Postgres
-- gives PUBLIC execute on every new function, and Supabase's defaults gave
-- anon everything on new tables (closed by
-- 20261206214500_close_signed_out_grants.sql). This makes a new table and a
-- new function the way a migration would (as postgres, in public) and checks
-- what anon gets. Rolled back.
--
-- Expected: every row reads PASS.

begin;

create table public.probe_new_table (id int);
create function public.probe_new_fn() returns int language sql as 'select 1';
create sequence public.probe_new_seq;

select case when not has_table_privilege('anon', 'public.probe_new_table', 'SELECT,INSERT,UPDATE,DELETE,TRUNCATE')
            then 'PASS' else 'FAIL' end as result, 'a new table gives anon nothing' as check_name
union all
select case when not has_function_privilege('anon', 'public.probe_new_fn()', 'EXECUTE')
            then 'PASS' else 'FAIL' end, 'a new function is not executable signed out'
union all
select case when not has_table_privilege('authenticated', 'public.probe_new_table', 'TRUNCATE,REFERENCES,TRIGGER')
            then 'PASS' else 'FAIL' end, 'a new table gives signed-in players no TRUNCATE'
union all
select case when not has_sequence_privilege('anon', 'public.probe_new_seq', 'USAGE,SELECT,UPDATE')
            then 'PASS' else 'FAIL' end, 'a new sequence gives anon nothing';

rollback;
