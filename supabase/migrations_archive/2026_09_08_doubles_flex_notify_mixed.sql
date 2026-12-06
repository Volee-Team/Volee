-- 2026_09_08_doubles_flex_notify_mixed.sql
--
-- Found in the 2026-09-08 PRD audit. The 2026_08_11 migration renamed the
-- Flex gender filter 'Both' → 'Mixed' and patched doubles_flex_feed and
-- doubles_flex_create_request, but not doubles_notify_on_flex_request --
-- the fan-out trigger that decides who hears about a new request. It still
-- tested `filter_gender = 'Both'`, which no row can satisfy any more, so a
-- request posted with the default (Mixed) filter notified nobody. Only the
-- feed still showed it, which is why the flow tests passed: the responder
-- found the request by opening Flex Play, not from a notification.
--
-- Same technique as the 08_11 patches: rewrite the live function's source
-- rather than restate it, so whatever else is deployed stays as-is. Fails
-- loudly if the predicate is not where we expect it.

do $$
declare
    src     text;
    out_src text;
begin
    select pg_get_functiondef('public.doubles_notify_on_flex_request()'::regprocedure)
      into src;

    if position('filter_gender = ''Both''' in src) = 0 then
        if position('filter_gender = ''Mixed''' in src) > 0 then
            raise notice 'doubles_notify_on_flex_request already uses Mixed — nothing to do';
            return;
        end if;
        raise exception 'doubles_notify_on_flex_request no longer contains the Both predicate — check it by hand';
    end if;

    out_src := replace(src, 'filter_gender = ''Both''', 'filter_gender = ''Mixed''');
    execute out_src;
end $$;
