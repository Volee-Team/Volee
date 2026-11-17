-- A phone's APNs token belongs to whoever is signed in on it, and only them.
--
-- Bug: the app upserted (user_id, token) on sign-in and never removed it.
-- deregisterPushToken existed but nothing called it, so signing out kept
-- the phone getting that user's pushes, and switching family accounts on
-- one phone left the token registered to every account that had used it.
-- RLS ("Users manage their own tokens") stops the client deleting another
-- user's row, so the hand-over has to happen here.
--
-- claim_push_token: drop this token from every other user, then register it
-- for the caller. Called on every sign-in / family switch / token refresh.
-- Sign-out deletes the caller's own row directly (RLS allows that).
--
-- Old app builds keep upserting directly and still work; they just don't
-- get the hand-over.

create or replace function public.claim_push_token(p_token text, p_platform text default 'ios')
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  uid uuid := auth.uid();
begin
  if uid is null then
    raise exception 'not signed in' using errcode = '42501';
  end if;
  -- APNs tokens are 64 hex chars today; allow some room, reject junk.
  if p_token is null or p_token !~ '^[0-9a-fA-F]{32,200}$' then
    raise exception 'invalid push token' using errcode = '22023';
  end if;

  delete from push_tokens where token = p_token and user_id <> uid;

  insert into push_tokens (user_id, token, platform, updated_at)
  values (uid, p_token, coalesce(p_platform, 'ios'), now())
  on conflict (user_id, token)
  do update set updated_at = now(), platform = excluded.platform;
end;
$$;

revoke all on function public.claim_push_token(text, text) from public, anon;
grant execute on function public.claim_push_token(text, text) to authenticated;
