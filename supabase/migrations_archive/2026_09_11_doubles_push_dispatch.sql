-- 2026_09_11_doubles_push_dispatch.sql
--
-- John 2026-09-11: "Make the doubles notifications push."
--
-- The outbox design (2026_07_30_doubles_notifications.sql) assumed pg_net
-- was unavailable. It is available on this project, just not installed --
-- so this installs it and drains the outbox the moment a row lands:
--
--     insert into doubles_notifications
--         -> trigger doubles_push_dispatch_trg
--         -> net.http_post(send-push, x-push-secret, {recipientUserId, title, body, data})
--         -> APNs (send-push looks up push_tokens for the recipient)
--
-- http_post is asynchronous: the insert never waits on Apple, and a push
-- failure never rolls back the notification. Results land in
-- net._http_response for inspection.
--
-- Auth: send-push (deployed v7, verify_jwt = false) accepts either a user
-- JWT or the PUSH_SHARED_SECRET header. The same secret is kept in Vault as
-- 'push_shared_secret'; the trigger reads it at call time, so rotating it is
-- one vault.update_secret + one `supabase secrets set`.
--
-- Payload: data.type is 'doubles' -- MainView routes that to Home, where the
-- doubles card and Action Required rows live. The original payload
-- (challengeId, matchId, requestId, seasonId) rides along for later, deeper
-- routing. The F6 daily ceiling is upstream (doubles_notify refuses to
-- insert a broadcast past the cap), so a capped row never reaches here.

create extension if not exists pg_net with schema extensions;

create or replace function public.doubles_push_dispatch()
returns trigger
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
    v_secret text;
    v_url    text := 'https://nkkgpoohmndngvivttdc.supabase.co/functions/v1/send-push';
begin
    select decrypted_secret into v_secret
      from vault.decrypted_secrets
     where name = 'push_shared_secret'
     limit 1;

    if v_secret is null then
        raise warning 'doubles_push_dispatch: no push_shared_secret in vault; notification % stays in-app only', new.id;
        return new;
    end if;

    perform net.http_post(
        url     := v_url,
        headers := jsonb_build_object(
                       'Content-Type',  'application/json',
                       'x-push-secret', v_secret),
        body    := jsonb_build_object(
                       'recipientUserId', new.recipient_id,
                       'title',           new.title,
                       'body',            new.body,
                       'data',            coalesce(new.payload, '{}'::jsonb)
                                          || jsonb_build_object('type', 'doubles',
                                                                'kind', new.kind,
                                                                'notificationId', new.id)),
        timeout_milliseconds := 8000
    );
    return new;
exception when others then
    -- Never let a push problem block the in-app notification.
    raise warning 'doubles_push_dispatch failed for %: %', new.id, sqlerrm;
    return new;
end;
$$;

revoke all on function public.doubles_push_dispatch() from public, anon, authenticated;

drop trigger if exists doubles_push_dispatch_trg on public.doubles_notifications;
create trigger doubles_push_dispatch_trg
    after insert on public.doubles_notifications
    for each row execute function public.doubles_push_dispatch();

comment on trigger doubles_push_dispatch_trg on public.doubles_notifications is
    'Pushes every new doubles notification through send-push via pg_net (2026-09-11).';
