-- runs-in: ci
-- messages_need_accepted_match.sql
--
-- Rule (CLAUDE.md, Safety: "Messaging is gated"; John 2026-12-07): two players
-- who aren't friends can message only once a challenge between them has been
-- accepted. A challenge that is still pending or counter-offered, or that
-- was declined or cancelled, opens nothing. Accepted, score pending and
-- completed matches keep the conversation open.
--
-- For each challenge status, A and B (two adult strangers) get exactly one
-- challenge in that status. As A, the probe asks can_message(B) and tries to
-- send B a message. Rolled back.
--
-- Expected: every row reads PASS.

begin;

create temporary table _r (check_name text, expected text, actual text) on commit drop;
grant all on _r to authenticated;

do $$
declare
  A constant uuid := 'a77ac000-0000-4000-8000-0000000000a1';
  B constant uuid := 'a77ac000-0000-4000-8000-0000000000b1';
  st text;
  sent int;
  ok boolean;
begin
  insert into auth.users (id, email, aud, role)
  values (A, 'dm-a@probe.invalid', 'authenticated', 'authenticated'),
         (B, 'dm-b@probe.invalid', 'authenticated', 'authenticated');
  insert into public.profiles (id, display_name, sport, date_of_birth, ntrp, tier, rating)
  values (A, 'DM A', 'tennis', '1990-01-01', 3.5, null, 350),
         (B, 'DM B', 'tennis', '1988-01-01', 3.5, null, 350);

  foreach st in array array['pending', 'counter_offered', 'declined', 'cancelled', 'no_show',
                            'accepted', 'score_pending', 'completed'] loop
    perform set_config('role', 'postgres', true);
    delete from public.messages where from_user = A;
    delete from public.challenges where (from_user, to_user) in ((A, B), (B, A));
    -- Received, not sent: the person challenged must not be able to message first either.
    insert into public.challenges (from_user, to_user, sport, status, challenge_type)
    values (B, A, 'tennis', st, 'direct');

    perform set_config('request.jwt.claims', json_build_object('sub', A, 'role', 'authenticated')::text, true);
    perform set_config('role', 'authenticated', true);
    ok := public.can_message(B);
    begin
      insert into public.messages (from_user, to_user, body) values (A, B, 'hi');
    exception when others then null; end;

    perform set_config('role', 'postgres', true);
    select count(*) into sent from public.messages where from_user = A and to_user = B;
    insert into _r values (format('%s challenge: can_message', st),
      case when st in ('accepted', 'score_pending', 'completed') then 'true' else 'false' end, ok::text);
    insert into _r values (format('%s challenge: message sent', st),
      case when st in ('accepted', 'score_pending', 'completed') then '1' else '0' end, sent::text);
  end loop;
end $$;

select case when expected = actual then 'PASS' else 'FAIL' end as result, check_name, expected, actual
from _r order by check_name;

rollback;
