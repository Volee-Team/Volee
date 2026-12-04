begin;
create temp table _res(step text, ok boolean, detail text);
do $$
declare
  a uuid := (select id from auth.users where email='owen.pike@volee.test');
  b uuid := (select id from auth.users where email='luca.moretti@volee.test');
  c uuid := (select id from auth.users where email='noah.brandt@volee.test');
  x text; j jsonb; pr record;
  procedure_as text;
begin
  -- A turned 18 before this season started (due), B is 16, C turned 18 mid-season.
  update profiles set tier=3, ntrp=null, ntrp_source=null, gender='Boys', date_of_birth='2008-01-15' where id=a;
  update profiles set tier=3, ntrp=null, ntrp_source=null, gender='Boys', date_of_birth='2010-01-15' where id=b;
  update profiles set tier=3, ntrp=null, ntrp_source=null, gender='Boys', date_of_birth='2008-08-01' where id=c;
  delete from friendships where (user_id in (a,b,c) and friend_id in (a,b,c));
  insert into friendships(user_id, friend_id, status) values (b,a,'accepted'),(b,c,'accepted');

  perform set_config('request.jwt.claims', json_build_object('sub',b,'role','authenticated')::text, true);
  insert into _res values ('B sees C (18 mid-season) as same bracket', public.same_bracket_as_me(c), null);
  insert into _res values ('B does not see A (season over)', not public.same_bracket_as_me(a), null);
  begin insert into challenges(from_user,to_user,sport) values (b,c,'tennis'); insert into _res values ('B can challenge C', true, null);
  exception when others then insert into _res values ('B can challenge C', false, sqlerrm); end;
  begin insert into challenges(from_user,to_user,sport) values (b,a,'tennis'); insert into _res values ('B blocked from A (mid-transition)', false, 'allowed');
  exception when others then insert into _res values ('B blocked from A (mid-transition)', true, sqlerrm); end;

  perform set_config('request.jwt.claims', json_build_object('sub',c,'role','authenticated')::text, true);
  j := public.adult_transition_status();
  insert into _res values ('C not due yet', not (j->>'due')::boolean, j::text);

  perform set_config('request.jwt.claims', json_build_object('sub',a,'role','authenticated')::text, true);
  j := public.adult_transition_status();
  insert into _res values ('A due', (j->>'due')::boolean, j::text);
  begin perform public.complete_adult_transition(7.0); insert into _res values ('bad NTRP rejected', false, 'allowed');
  exception when others then insert into _res values ('bad NTRP rejected', true, sqlerrm); end;
  j := public.complete_adult_transition(3.5, true);
  select * into pr from profiles where id=a;
  insert into _res values ('A converted', pr.ntrp=3.5 and pr.tier is null and pr.gender='Mens' and pr.rating=350 and pr.ntrp_source='usta_official', row(pr.ntrp,pr.tier,pr.gender,pr.rating,pr.ntrp_source)::text);
  insert into _res values ('A no longer due', not (public.adult_transition_status()->>'due')::boolean, null);
  begin perform public.complete_adult_transition(3.5); insert into _res values ('second run rejected', false, 'allowed');
  exception when others then insert into _res values ('second run rejected', true, sqlerrm); end;

  perform set_config('request.jwt.claims', json_build_object('sub',b,'role','authenticated')::text, true);
  begin insert into challenges(from_user,to_user,sport) values (b,a,'tennis'); insert into _res values ('B blocked from adult A', false, 'allowed');
  exception when others then insert into _res values ('B blocked from adult A', true, sqlerrm); end;
  insert into _res values ('still friends', exists(select 1 from friendships where user_id=b and friend_id=a and status='accepted'), null);
end $$;
select step, ok, detail from _res;
rollback;
