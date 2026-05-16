-- End-to-end Glicko-2 test: pick two same-bucket adults, fake a match
-- between them, call report_match_result, show before/after rating + RD +
-- volatility for BOTH players, then ROLLBACK so nothing persists.
--
-- Expected outcome:
--   * Winner: rating goes UP, RD shrinks slightly, vol roughly unchanged.
--   * Loser:  rating goes DOWN by a symmetric amount, RD shrinks
--             slightly, vol roughly unchanged.
--   * Both:   last_ranked_match_at = NOW().
--   * A `matches` row is inserted with p1_rank_before/after.
--
-- All changes are reverted by the ROLLBACK at the bottom. Run this as
-- often as you like; the live data is unchanged.

BEGIN;

-- 1. Capture pre-state for two NTRP-3.5 adults (any pair works - we
--    just need the same bucket so the rating delta isn't dwarfed by a
--    huge rating gap).
DROP TABLE IF EXISTS _glicko_pre;
CREATE TEMP TABLE _glicko_pre AS
SELECT id, display_name,
       rating, rating_deviation, rating_volatility,
       ntrp, tier,
       last_ranked_match_at,
       ROW_NUMBER() OVER (ORDER BY id) AS pos
  FROM profiles
 WHERE ntrp = 3.5
   AND COALESCE(is_managing_parent, false) = false
 ORDER BY id
 LIMIT 2;

-- 2. Insert a fake accepted challenge between them.
WITH ids AS (SELECT pos, id FROM _glicko_pre)
INSERT INTO challenges (
    from_user, to_user, sport, status, is_ranked,
    challenge_type, scheduled_for, message
) VALUES (
    (SELECT id FROM ids WHERE pos = 1),
    (SELECT id FROM ids WHERE pos = 2),
    'tennis', 'accepted', true,
    'direct', NOW() - INTERVAL '1 hour',
    'GLICKO2 E2E TEST - will be rolled back'
);

-- 3. Call report_match_result. p1 (pos = 1) is the winner.
DO $$
DECLARE
    v_challenge_id uuid;
    v_winner_id    uuid;
BEGIN
    SELECT id INTO v_challenge_id
      FROM challenges
     WHERE message = 'GLICKO2 E2E TEST - will be rolled back'
     ORDER BY created_at DESC
     LIMIT 1;
    SELECT id INTO v_winner_id FROM _glicko_pre WHERE pos = 1;
    PERFORM public.report_match_result(v_challenge_id, v_winner_id, '6-3 6-4');
END $$;

-- 4. Show before/after for both players.
SELECT
    CASE WHEN pre.pos = 1 THEN 'WINNER' ELSE 'LOSER' END AS role,
    pre.display_name,
    pre.rating  AS rating_before,
    post.rating AS rating_after,
    (post.rating - pre.rating) AS delta_rating,
    ROUND(pre.rating_deviation::numeric, 2)  AS rd_before,
    ROUND(post.rating_deviation::numeric, 2) AS rd_after,
    ROUND((post.rating_deviation - pre.rating_deviation)::numeric, 2) AS delta_rd,
    ROUND(post.rating_volatility::numeric, 6) AS vol_after,
    post.last_ranked_match_at AS last_match_at,
    post.tier AS tier_after,
    post.ntrp AS ntrp_after,
    -- Verdicts
    CASE
        WHEN pre.pos = 1 AND post.rating > pre.rating THEN 'OK: winner rating UP'
        WHEN pre.pos = 1                              THEN 'FAIL: winner rating did NOT go up'
        WHEN pre.pos = 2 AND post.rating < pre.rating THEN 'OK: loser rating DOWN'
        WHEN pre.pos = 2                              THEN 'FAIL: loser rating did NOT go down'
    END AS verdict,
    CASE
        WHEN post.last_ranked_match_at > pre.last_ranked_match_at
          OR (pre.last_ranked_match_at IS NULL AND post.last_ranked_match_at IS NOT NULL)
        THEN 'OK: last_ranked_match_at touched'
        ELSE 'FAIL: last_ranked_match_at NOT touched'
    END AS touch_verdict,
    CASE
        WHEN abs(post.rating_deviation - pre.rating_deviation) < 0.01
        THEN 'FAIL: RD did NOT change'
        WHEN post.rating_deviation < pre.rating_deviation
        THEN 'OK: RD shrunk (more confident)'
        ELSE 'NOTE: RD grew (unusual but allowed)'
    END AS rd_verdict
  FROM _glicko_pre pre
  JOIN profiles post ON post.id = pre.id
 ORDER BY pre.pos;

-- 5. Also show the matches row that got inserted, to confirm rank-before/
--    rank-after captured correctly.
SELECT
    'matches row inserted' AS check,
    m.score,
    m.p1_rank_before, m.p1_rank_after,
    m.p2_rank_before, m.p2_rank_after,
    m.played_at
  FROM matches m
  JOIN challenges c ON c.id = m.challenge_id
 WHERE c.message = 'GLICKO2 E2E TEST - will be rolled back';

-- 6. Roll everything back. After this, the DB is identical to its state
--    before the test ran.
ROLLBACK;
