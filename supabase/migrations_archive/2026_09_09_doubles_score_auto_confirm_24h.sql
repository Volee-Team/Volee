-- 2026_09_09_doubles_score_auto_confirm_24h.sql
--
-- PRD risk F7, John 2026-09-09: "Should auto-confirm after 24 hrs."
--
-- Until now a doubles score sat in pending_confirm until the other team
-- tapped Confirm or Dispute. A team that never opened the app held the
-- result -- and the standings -- hostage indefinitely. Singles has had the
-- same rule since 2026-05-21 (auto_accept_stale_scores); this is the
-- doubles twin, on the same 10-minute cron cadence.
--
-- The window runs from doubles_matches.reported_at. Confirmation is written
-- with confirmed_by NULL so it's distinguishable from a human confirm, and
-- the challenge flips to 'confirmed' exactly as doubles_settle_score does.
-- The doubles_notify_on_match trigger already tells the reporting team
-- "Result confirmed" on the status change; this adds a note to the team that
-- let the clock run out, so nobody is surprised by a result they never saw.
--
-- The two-key rule stays for disputes: within the 24 hours either Confirm or
-- Dispute still works. Auto-confirm only closes the door on silence.

create or replace function public.doubles_auto_confirm_stale_scores()
returns integer
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
    r record;
    n int := 0;
    v_reporter_team uuid;
    v_other_team    uuid;
begin
    for r in
        select m.id, m.challenge_id, m.reported_by,
               c.challenger_team_id, c.challenged_team_id
          from public.doubles_matches m
          join public.doubles_challenges c on c.id = m.challenge_id
         where m.status = 'pending_confirm'
           and m.reported_at is not null
           and m.reported_at < now() - interval '24 hours'
    loop
        begin
            update public.doubles_matches
               set status = 'confirmed', confirmed_by = null, confirmed_at = now()
             where id = r.id and status = 'pending_confirm';

            update public.doubles_challenges
               set state = 'confirmed', updated_at = now()
             where id = r.challenge_id;

            v_reporter_team := case
                when public.doubles_is_team_member(r.challenger_team_id, r.reported_by)
                    then r.challenger_team_id else r.challenged_team_id end;
            v_other_team := case when v_reporter_team = r.challenger_team_id
                                 then r.challenged_team_id else r.challenger_team_id end;

            perform public.doubles_notify_team(
                v_other_team, 'score_confirmed',
                'Score confirmed automatically',
                'Nobody on your team confirmed or disputed the reported score within 24 hours, so it now counts.',
                jsonb_build_object('type','match','matchId', r.id, 'challengeId', r.challenge_id));

            n := n + 1;
        exception when others then
            raise warning 'doubles_auto_confirm_stale_scores failed for match %: %', r.id, sqlerrm;
        end;
    end loop;
    return n;
end;
$$;

comment on function public.doubles_auto_confirm_stale_scores() is
  'Cron: any doubles score left in pending_confirm for 24h is confirmed and counted (PRD F7, John 2026-09-09). Returns the number confirmed.';

revoke all on function public.doubles_auto_confirm_stale_scores() from public, anon, authenticated;

create index if not exists idx_doubles_matches_pending_reported_at
    on public.doubles_matches (reported_at)
    where status = 'pending_confirm';

do $$
begin
  perform cron.unschedule('doubles_auto_confirm_stale_scores');
exception when others then
  null;
end $$;

select cron.schedule(
    'doubles_auto_confirm_stale_scores',
    '*/10 * * * *',
    $cron$select public.doubles_auto_confirm_stale_scores();$cron$
);
