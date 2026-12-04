-- John 2026-09-30:
--   * "Follow the spec: 2.5-5." New NTRP picks are 2.5-5.0. The column keeps
--     its 1.5-7.0 range (we may need it later), and existing ratings stay.
--   * A team that hasn't played (0-0) ranks below every team with a win but
--     above a winless team with losses. Before, a 0-2 team that took a set
--     outranked 0-0 on sets won.

begin;

-- Every server-side NTRP pick: adult transition, family transfer, rate_myself.
do $$
declare
    f   text;
    src text;
begin
    foreach f in array array[
        'public.complete_adult_transition(numeric, boolean)',
        'public.family_transfer_accept(numeric)',
        'public.rate_myself(numeric)'
    ] loop
        src := pg_get_functiondef(f::regprocedure);
        if position('(2.0, 2.5, 3.0, 3.5, 4.0, 4.5, 5.0)' in src) = 0 then
            continue;   -- this one doesn't carry the list itself
        end if;
        execute replace(src, '(2.0, 2.5, 3.0, 3.5, 4.0, 4.5, 5.0)', '(2.5, 3.0, 3.5, 4.0, 4.5, 5.0)');
    end loop;
end $$;

-- Standings: after win ratio and wins, fewer losses ranks higher.
do $$
declare
    def  text := pg_get_viewdef('public.doubles_standings'::regclass);
    opts text[] := (select reloptions from pg_class where oid = 'public.doubles_standings'::regclass);
    old  text := 'COALESCE(pt.wins, (0)::bigint) DESC, COALESCE(pt.sets_won, (0)::bigint) DESC';
    new  text := 'COALESCE(pt.wins, (0)::bigint) DESC, COALESCE(pt.losses, (0)::bigint), COALESCE(pt.sets_won, (0)::bigint) DESC';
begin
    if position(old in def) = 0 then
        raise exception 'doubles_standings changed shape; update this migration';
    end if;
    execute format('create or replace view public.doubles_standings %s as %s',
                   case when opts is null then '' else 'with (' || array_to_string(opts, ', ') || ')' end,
                   replace(def, old, new));
end $$;

commit;
