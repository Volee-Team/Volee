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
 BEGIN
     SELECT * INTO v_challenge FROM challenges WHERE id = p_challenge_id;
     IF NOT FOUND THEN RAISE EXCEPTION 'Challenge not found: %', p_challenge_id; END IF;

     SELECT * INTO v_winner_profile FROM profiles WHERE id = p_winner_id;

     v_loser_id := CASE WHEN v_challenge.from_user = p_winner_id
                        THEN v_challenge.to_user
                        ELSE v_challenge.from_user END;
     SELECT * INTO v_loser_profile FROM profiles WHERE id = v_loser_id;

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

     -- Helper: tier from rating
     -- 1=100-199, 2=200-299, 3=300-399, 4=400-499, 5=500-599, 6=600+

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
     -- Loser rating unchanged — no UPDATE needed

     UPDATE challenges
     SET status          = 'completed',
         proposed_score  = p_score,
         proposed_winner = p_winner_id
     WHERE id = p_challenge_id;

     INSERT INTO matches (
         challenge_id, p1, p2, winner, score, played_at,
         p1_rank_before, p1_rank_after,
         p2_rank_before, p2_rank_after,
         sport
     ) VALUES (
         p_challenge_id,
         CASE WHEN v_challenge.from_user = p_winner_id THEN p_winner_id ELSE v_loser_id END,
         CASE WHEN v_challenge.from_user = p_winner_id THEN v_loser_id  ELSE p_winner_id END,
         p_winner_id,
         p_score,
         NOW(),
         COALESCE(v_winner_profile.rating, 100),
         v_new_winner_rating,
         COALESCE(v_loser_profile.rating, 100),
         v_new_loser_rating,
         COALESCE(v_challenge.sport, 'tennis')
     );
 END;
 $$;

 GRANT EXECUTE ON FUNCTION report_match_result(UUID, UUID, TEXT) TO authenticated;
*/
