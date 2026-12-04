-- Regression probe for 2026_06_19_messages_gate_rls.sql
--
-- EXPECT: zero rows. Any row = the DM gate weakened or removed.
--
-- Behavior verified live 2026-06-19 (all writes rolled back):
--   no relationship -> blocked; cross-bracket (even a trigger-bypassed
--   legacy accepted friendship) -> can_message=false + INSERT blocked;
--   same-bracket accepted friends -> allowed; same-bracket active match
--   -> allowed; anon REST insert -> RLS denied.

-- 1. can_message exists, SECURITY DEFINER, pinned search_path.
select 'VIOLATION: can_message missing/insecure' as issue
where not exists (
  select 1 from pg_proc p join pg_namespace n on n.oid = p.pronamespace
  where n.nspname = 'public' and p.proname = 'can_message' and p.prosecdef
    and p.proconfig is not null
    and exists (select 1 from unnest(p.proconfig) c where c like 'search_path=%'))

union all

-- 2. messages INSERT policy must invoke the gate.
select 'VIOLATION: messages INSERT policy missing can_message gate'
where not exists (
  select 1 from pg_policies
  where schemaname = 'public' and tablename = 'messages' and cmd = 'INSERT'
    and coalesce(with_check, '') like '%can_message%')

union all

-- 3. messages INSERT policy must still pin the sender to auth.uid().
select 'VIOLATION: messages INSERT policy missing from_user guard'
where not exists (
  select 1 from pg_policies
  where schemaname = 'public' and tablename = 'messages' and cmd = 'INSERT'
    and coalesce(with_check, '') like '%from_user = auth.uid()%')

union all

-- 4. messages must not be anon/public-insertable.
select 'VIOLATION: messages INSERT exposed to anon/public'
from pg_policies
where schemaname = 'public' and tablename = 'messages' and cmd = 'INSERT'
  and roles::text ~ '(anon|public)'

union all

-- 5. can_message must not be anon-executable.
select 'VIOLATION: can_message is anon-executable'
where has_function_privilege('anon', 'public.can_message(uuid)'::regprocedure, 'EXECUTE');
