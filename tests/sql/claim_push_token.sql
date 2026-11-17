-- Regression probe for 2026_11_17_claim_push_token.sql
--
-- Bug: sign-out never removed the phone's push token, and switching family
-- accounts left one phone registered to every account that had used it.
-- claim_push_token hands a token to the caller and removes it from others.
--
-- Read-only. Expect every *_ok = true.
select
  not has_function_privilege('anon', 'public.claim_push_token(text,text)', 'EXECUTE')         as anon_blocked_ok,
  has_function_privilege('authenticated', 'public.claim_push_token(text,text)', 'EXECUTE')    as authenticated_allowed_ok,
  (select prosecdef from pg_proc where oid = 'public.claim_push_token(text,text)'::regprocedure) as security_definer_ok,
  -- One phone, one account: no token registered to two users.
  not exists (select 1 from push_tokens group by token having count(distinct user_id) > 1)    as no_shared_tokens_ok;
