-- Removes everything the transfer probe created. @volee.test only.
do $$
declare k uuid := (select id from auth.users where email in ('xferprobe@volee.test') or email like 'xferprobe_kid@kid.volee.local' limit 1);
        f uuid := (select id from family_groups where name = 'Transfer Probe'
                     and owner_id = (select id from auth.users where email = 'alex.doyle@volee.test'));
begin
  delete from doubles_notifications where kind = 'family_transfer'
     and recipient_id = (select id from auth.users where email = 'alex.doyle@volee.test');
  if k is not null then delete from auth.users where id = k; end if;   -- cascades profile, members, transfers
  if f is not null then delete from family_groups where id = f; end if;
end $$;
select json_build_object('probe_users', (select count(*) from auth.users where email like 'xferprobe%'),
                         'probe_family', (select count(*) from family_groups where name = 'Transfer Probe'));
