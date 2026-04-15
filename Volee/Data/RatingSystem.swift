//
//  RatingSystem.swift
//  Volee
//
//  V-Rating formula, Growth XP rules, and the SQL RPC to run in Supabase.
//

/*
 ═══════════════════════════════════════════════════════════════════════
  SUPABASE MIGRATIONS NEEDED — run these in the Supabase SQL editor:

  1. Add cancelled_by column (for cancel notifications):
     ALTER TABLE challenges ADD COLUMN IF NOT EXISTS cancelled_by uuid;

  2. Re-run CREATE OR REPLACE FUNCTION report_match_result below
     (simplified ranking: beat someone above you → jump one above them)

 ═══════════════════════════════════════════════════════════════════════
  RANKING RULE (simple)
  Beat someone ranked above you  → winner.rating = loser.rating + 1
  Beat someone ranked below you  → winner.rating += 3 (activity bonus)
  Loser: rating unchanged
 ═══════════════════════════════════════════════════════════════════════

  EFFORT — Growth XP, awarded after EVERY match:
    Competitive win:          +3 XP
    Competitive loss:         +2 XP  (you showed up, you improve)
    Close competitive loss:   +3 XP  (going 3 sets = extra point)
    Casual / Unstructured:    +2 XP  (still earns time-on-court)

  SKILL — Elo-style, winners only, no deductions for losing:
    K factor by format:
      best_of_3     K = 32  (full weight)
      pro_set       K = 26  (80%)
      fast4         K = 22  (70%)
      unstructured  K = 0   (no competitive impact)

    expected  = 1 / (1 + 10 ^ ((opponentRating - myRating) / 400))
    skillGain = K * (1 - expected)           [always >= 0]
    Decisive 2-0 Best-of-3 win: skillGain * 1.1

    Winner:  +skillGain + growthXP
    Loser:   +growthXP only  (NEVER subtract points)

 ═══════════════════════════════════════════════════════════════════════
  SQL — run once in Supabase SQL editor to replace existing function
 ═══════════════════════════════════════════════════════════════════════

 Also run these ALTER statements first if not already done:
   ALTER TABLE challenges ADD COLUMN IF NOT EXISTS proposed_score text;
   ALTER TABLE challenges ADD COLUMN IF NOT EXISTS proposed_winner uuid;
   ALTER TABLE challenges ADD COLUMN IF NOT EXISTS proposed_by uuid;
   ALTER TABLE challenges ALTER COLUMN to_user DROP NOT NULL;

   -- Allow 'score_pending' as a valid challenge status:
   ALTER TABLE challenges DROP CONSTRAINT IF EXISTS challenges_status_check;
   ALTER TABLE challenges ADD CONSTRAINT challenges_status_check
     CHECK (status IN (
       'pending','accepted','declined','completed',
       'counter_offered','cancelled','score_pending'
     ));

 CREATE OR REPLACE FUNCTION report_match_result(
     p_challenge_id UUID,
     p_winner_id    UUID,
     p_score        TEXT DEFAULT NULL
 )
 RETURNS void LANGUAGE plpgsql SECURITY DEFINER AS $$
 DECLARE
     v_challenge         challenges%ROWTYPE;
     v_winner_profile    profiles%ROWTYPE;
     v_loser_id          UUID;
     v_loser_profile     profiles%ROWTYPE;
     v_new_winner_rating INT;
     v_new_loser_rating  INT;
     v_p1_pos_before     INT;
     v_p2_pos_before     INT;
     v_p1_pos_after      INT;
     v_p2_pos_after      INT;
     v_ladder_city       TEXT;
     v_ladder_tier       INT;
     v_ladder_gender     TEXT;
 BEGIN
     SELECT * INTO v_challenge FROM challenges WHERE id = p_challenge_id;
     IF NOT FOUND THEN RAISE EXCEPTION 'Challenge not found: %', p_challenge_id; END IF;

     SELECT * INTO v_winner_profile FROM profiles WHERE id = p_winner_id;

     v_loser_id := CASE WHEN v_challenge.from_user = p_winner_id
                        THEN v_challenge.to_user
                        ELSE v_challenge.from_user END;
     SELECT * INTO v_loser_profile FROM profiles WHERE id = v_loser_id;

     -- Use winner's city/tier/gender for the ladder context
     v_ladder_city   := LOWER(COALESCE(v_winner_profile.city, ''));
     v_ladder_tier   := COALESCE(v_winner_profile.tier, 1);
     v_ladder_gender := COALESCE(v_winner_profile.gender, '');

     -- Compute BEFORE ladder positions (position = count of players with higher rating + 1)
     SELECT COUNT(*) + 1 INTO v_p1_pos_before
     FROM profiles
     WHERE LOWER(COALESCE(city,'')) = v_ladder_city
       AND COALESCE(tier,1) = v_ladder_tier
       AND COALESCE(gender,'') = v_ladder_gender
       AND rating > (SELECT rating FROM profiles WHERE id = v_challenge.from_user);

     SELECT COUNT(*) + 1 INTO v_p2_pos_before
     FROM profiles
     WHERE LOWER(COALESCE(city,'')) = v_ladder_city
       AND COALESCE(tier,1) = v_ladder_tier
       AND COALESCE(gender,'') = v_ladder_gender
       AND rating > (SELECT rating FROM profiles WHERE id = v_challenge.to_user);

     -- Simple ranking rule:
     --   Beat someone ranked above you  → your new rating = their rating + 1
     --   Beat someone ranked below you  → you gain +3 (activity bonus)
     --   Loser: no change
     IF COALESCE(v_winner_profile.rating, 100) <= COALESCE(v_loser_profile.rating, 100) THEN
         v_new_winner_rating := LEAST(700, COALESCE(v_loser_profile.rating, 100) + 1);
     ELSE
         v_new_winner_rating := LEAST(700, COALESCE(v_winner_profile.rating, 100) + 3);
     END IF;
     v_new_loser_rating := COALESCE(v_loser_profile.rating, 100);  -- loser unchanged

     UPDATE profiles
     SET rating = v_new_winner_rating,
         tier   = CASE
             WHEN v_new_winner_rating < 200 THEN 1
             WHEN v_new_winner_rating < 300 THEN 2
             WHEN v_new_winner_rating < 400 THEN 3
             WHEN v_new_winner_rating < 500 THEN 4
             WHEN v_new_winner_rating < 600 THEN 5
             ELSE 6 END
     WHERE id = p_winner_id;

     -- Compute AFTER ladder positions (after the rating update)
     SELECT COUNT(*) + 1 INTO v_p1_pos_after
     FROM profiles
     WHERE LOWER(COALESCE(city,'')) = v_ladder_city
       AND COALESCE(tier,1) = v_ladder_tier
       AND COALESCE(gender,'') = v_ladder_gender
       AND rating > (SELECT rating FROM profiles WHERE id = v_challenge.from_user);

     SELECT COUNT(*) + 1 INTO v_p2_pos_after
     FROM profiles
     WHERE LOWER(COALESCE(city,'')) = v_ladder_city
       AND COALESCE(tier,1) = v_ladder_tier
       AND COALESCE(gender,'') = v_ladder_gender
       AND rating > (SELECT rating FROM profiles WHERE id = v_challenge.to_user);

     UPDATE challenges
     SET status          = 'completed',
         proposed_score  = p_score,
         proposed_winner = p_winner_id
     WHERE id = p_challenge_id;

     -- p1 = from_user, p2 = to_user. Rank fields store LADDER POSITIONS (1st, 2nd…).
     INSERT INTO matches (
         challenge_id, p1, p2, winner, score, played_at,
         p1_rank_before, p1_rank_after,
         p2_rank_before, p2_rank_after,
         sport
     ) VALUES (
         p_challenge_id,
         v_challenge.from_user,
         v_challenge.to_user,
         p_winner_id,
         p_score,
         NOW(),
         v_p1_pos_before, v_p1_pos_after,
         v_p2_pos_before, v_p2_pos_after,
         COALESCE(v_challenge.sport, 'tennis')
     );
 END;
 $$;

 GRANT EXECUTE ON FUNCTION report_match_result(UUID, UUID, TEXT) TO authenticated;
*/
