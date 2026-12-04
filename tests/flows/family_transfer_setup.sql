-- Throwaway family for the transfer probe, owned by a @volee.test account.
do $$
declare o uuid := (select id from auth.users where email='alex.doyle@volee.test'); f uuid;
begin
  if exists (select 1 from family_groups where owner_id=o) then return; end if;
  insert into family_groups (owner_id, name, subscription_status, plan_tier) values (o, 'Transfer Probe', 'active', 'family') returning id into f;
  insert into family_members (family_id, user_id, role) values (f, o, 'owner');
end $$;
