# Volee — SQL Migrations (Run Before TestFlight)

Run all of these in the **Supabase SQL Editor** in order.
All statements use IF NOT EXISTS / IF EXISTS so they're safe to re-run.

---

## 1. Profiles Table

```sql
ALTER TABLE profiles ADD COLUMN IF NOT EXISTS utr double precision;
ALTER TABLE profiles ADD COLUMN IF NOT EXISTS age_range text;
ALTER TABLE profiles ADD COLUMN IF NOT EXISTS city text;
ALTER TABLE profiles ADD COLUMN IF NOT EXISTS parent_name text;
ALTER TABLE profiles ADD COLUMN IF NOT EXISTS favorite_shot text;
ALTER TABLE profiles ADD COLUMN IF NOT EXISTS known_for text;
ALTER TABLE profiles ADD COLUMN IF NOT EXISTS biggest_moment text;
ALTER TABLE profiles ADD COLUMN IF NOT EXISTS outside_tennis text;
```

---

## 2. Challenges Table

Open challenges use the main `challenges` table with `challenge_type = 'open'`.
Add all missing columns:

```sql
-- Match format (best_of_3, pro_set, fast4)
ALTER TABLE challenges ADD COLUMN IF NOT EXISTS match_format text;

-- Counter offer support
ALTER TABLE challenges ADD COLUMN IF NOT EXISTS counter_offer_date timestamptz;
ALTER TABLE challenges ADD COLUMN IF NOT EXISTS counter_offer_message text;

-- Open challenge fields
ALTER TABLE challenges ADD COLUMN IF NOT EXISTS challenge_type text NOT NULL DEFAULT 'direct';
ALTER TABLE challenges ADD COLUMN IF NOT EXISTS range_miles double precision;
ALTER TABLE challenges ADD COLUMN IF NOT EXISTS city text;
ALTER TABLE challenges ADD COLUMN IF NOT EXISTS is_ranked boolean DEFAULT true;

-- Extra match details
ALTER TABLE challenges ADD COLUMN IF NOT EXISTS guest_fee text;
ALTER TABLE challenges ADD COLUMN IF NOT EXISTS balls_provided text;
ALTER TABLE challenges ADD COLUMN IF NOT EXISTS court_info text;
ALTER TABLE challenges ADD COLUMN IF NOT EXISTS advice text;

-- Counter offer location (added in session 3)
ALTER TABLE challenges ADD COLUMN IF NOT EXISTS counter_offer_location text;

-- Full status constraint — MUST include score_pending, counter_offered, cancelled
ALTER TABLE challenges DROP CONSTRAINT IF EXISTS challenges_status_check;
ALTER TABLE challenges ADD CONSTRAINT challenges_status_check
  CHECK (status IN (
    'pending', 'accepted', 'declined', 'completed',
    'counter_offered', 'cancelled', 'score_pending'
  ));
```

---

## 3. Matches Table

```sql
ALTER TABLE matches ADD COLUMN IF NOT EXISTS is_ranked boolean DEFAULT true;
```

---

## 4. Indexes (performance)

```sql
CREATE INDEX IF NOT EXISTS idx_challenges_type ON challenges(challenge_type);
CREATE INDEX IF NOT EXISTS idx_challenges_status ON challenges(status);
CREATE INDEX IF NOT EXISTS idx_challenges_from_user ON challenges(from_user);
CREATE INDEX IF NOT EXISTS idx_challenges_created ON challenges(created_at DESC);
```

---

## 5. RLS Policies — Challenges

```sql
-- Users can see challenges they're part of OR any open challenge
DROP POLICY IF EXISTS "Users can view their challenges" ON challenges;
CREATE POLICY "Users can view their challenges"
  ON challenges FOR SELECT
  USING (
    auth.uid() = from_user
    OR auth.uid() = to_user
    OR challenge_type = 'open'
  );

-- Users can insert their own challenges
DROP POLICY IF EXISTS "Users can insert challenges" ON challenges;
CREATE POLICY "Users can insert challenges"
  ON challenges FOR INSERT
  WITH CHECK (auth.uid() = from_user);

-- Users can update challenges they're part of
DROP POLICY IF EXISTS "Users can update their challenges" ON challenges;
CREATE POLICY "Users can update their challenges"
  ON challenges FOR UPDATE
  USING (
    auth.uid() = from_user
    OR auth.uid() = to_user
  );

-- Users can delete their own challenges
DROP POLICY IF EXISTS "Users can delete their challenges" ON challenges;
CREATE POLICY "Users can delete their challenges"
  ON challenges FOR DELETE
  USING (auth.uid() = from_user);
```

---

## 6. RLS Policies — Profiles

```sql
-- Everyone can read profiles (ladder, social, challenges all need this)
DROP POLICY IF EXISTS "Profiles are viewable by everyone" ON profiles;
CREATE POLICY "Profiles are viewable by everyone"
  ON profiles FOR SELECT
  USING (true);

-- Users can only update their own profile
DROP POLICY IF EXISTS "Users can update own profile" ON profiles;
CREATE POLICY "Users can update own profile"
  ON profiles FOR UPDATE
  USING (auth.uid() = id);

-- Users can insert their own profile
DROP POLICY IF EXISTS "Users can insert own profile" ON profiles;
CREATE POLICY "Users can insert own profile"
  ON profiles FOR INSERT
  WITH CHECK (auth.uid() = id);
```

---

## 7. Score Proposal Columns + Status Constraint

```sql
-- Score confirmation columns
ALTER TABLE challenges ADD COLUMN IF NOT EXISTS proposed_score text;
ALTER TABLE challenges ADD COLUMN IF NOT EXISTS proposed_winner uuid;
ALTER TABLE challenges ADD COLUMN IF NOT EXISTS proposed_by uuid;

-- Allow to_user to be null (open challenges have no to_user until accepted)
ALTER TABLE challenges ALTER COLUMN to_user DROP NOT NULL;

-- Full status constraint (includes score_pending and cancelled)
ALTER TABLE challenges DROP CONSTRAINT IF EXISTS challenges_status_check;
ALTER TABLE challenges ADD CONSTRAINT challenges_status_check
  CHECK (status IN (
    'pending','accepted','declined','completed',
    'counter_offered','cancelled','score_pending'
  ));
```

---

## 8. report_match_result Function (REQUIRED for scores + ratings)

Paste the entire block below. This updates ratings and stores **ladder positions** (1st, 2nd…) in the match record.

Ranking rule: beat someone above you → your rating = their rating + 1. Beat someone below → +3. Loser unchanged.

```sql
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
        challenge_id, p1, p2, winner, reported_by, score, played_at,
        p1_rank_before, p1_rank_after,
        p2_rank_before, p2_rank_after,
        sport
    ) VALUES (
        p_challenge_id,
        v_challenge.from_user,
        v_challenge.to_user,
        p_winner_id,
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
```

---

## 9. Seasonal Ladder Reset Function

The app calls this via `perform_season_reset()` RPC when a new season is detected client-side.
For beta, the first user to open the app after the season boundary triggers it.
For production, move to a Supabase Edge Function on a cron schedule.

```sql
-- Optional: create a table to archive season history
CREATE TABLE IF NOT EXISTS season_history (
    id           uuid DEFAULT gen_random_uuid() PRIMARY KEY,
    season       int NOT NULL,
    player_id    uuid REFERENCES profiles(id),
    final_rating int,
    final_tier   int,
    archived_at  timestamptz DEFAULT now()
);

CREATE OR REPLACE FUNCTION perform_season_reset()
RETURNS void LANGUAGE plpgsql SECURITY DEFINER AS $$
DECLARE
    v_season int;
BEGIN
    -- Compute season number (Season 1 = March 1 2026, new season every 4 months)
    v_season := GREATEST(1,
        FLOOR(EXTRACT(EPOCH FROM (NOW() - '2026-03-01'::timestamptz))
              / (4 * 30.44 * 86400))::int + 1
    );

    -- Archive current ratings
    INSERT INTO season_history (season, player_id, final_rating, final_tier)
    SELECT v_season - 1, id, rating, COALESCE(tier, 1)
    FROM profiles
    WHERE rating IS NOT NULL;

    -- Soft reset: move rating 60% toward 300 (not a hard zero)
    -- Players who finished high still start above beginners
    UPDATE profiles
    SET rating = GREATEST(100, ROUND(rating * 0.4 + 300 * 0.6)::int),
        tier   = CASE
            WHEN GREATEST(100, ROUND(rating * 0.4 + 300 * 0.6)::int) < 200 THEN 1
            WHEN GREATEST(100, ROUND(rating * 0.4 + 300 * 0.6)::int) < 300 THEN 2
            WHEN GREATEST(100, ROUND(rating * 0.4 + 300 * 0.6)::int) < 400 THEN 3
            WHEN GREATEST(100, ROUND(rating * 0.4 + 300 * 0.6)::int) < 500 THEN 4
            WHEN GREATEST(100, ROUND(rating * 0.4 + 300 * 0.6)::int) < 600 THEN 5
            ELSE 6 END;
END;
$$;

-- Only service role can call this directly (app calls via RPC as authenticated)
REVOKE EXECUTE ON FUNCTION perform_season_reset() FROM PUBLIC;
GRANT  EXECUTE ON FUNCTION perform_season_reset() TO authenticated;
```

---

## ✅ Run Order

1. Profiles columns
2. Challenges columns + constraint  ← **includes score_pending + counter_offer_location**
3. Matches column
4. Indexes
5. RLS — Challenges
6. RLS — Profiles
7. Score columns + status constraint  ← **re-runs safe; REQUIRED before match reporting**
8. `report_match_result` function      ← **REQUIRED for ratings to update**
9. `perform_season_reset` function     ← needed before Season 2 (July 2026)
10. `accept_open_challenge` function   ← **REQUIRED or accepting open challenges fails silently**
11. `counter_challenge` function       ← **REQUIRED for counter-counter to work**

**Paste each block into the Supabase SQL editor and hit Run. All safe to re-run.**

---

## 10. accept_open_challenge Function (REQUIRED — RLS bypass for open challenge acceptance)

The accepting user is not `from_user` or `to_user` when they accept, so a SECURITY DEFINER function
is needed to bypass the RLS UPDATE policy.

```sql
CREATE OR REPLACE FUNCTION accept_open_challenge(
    p_challenge_id UUID,
    p_user_id      UUID
)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER AS $$
BEGIN
    UPDATE challenges
    SET status  = 'accepted',
        to_user = p_user_id
    WHERE id             = p_challenge_id
      AND challenge_type = 'open'
      AND status         = 'pending'
      AND from_user     != p_user_id;  -- can't accept your own challenge

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Open challenge not found, already accepted, or you are the poster';
    END IF;
END;
$$;

GRANT EXECUTE ON FUNCTION accept_open_challenge(UUID, UUID) TO authenticated;
```

---

## 11. counter_challenge Function (REQUIRED — RLS bypass for counter-counter)

The standard RLS UPDATE policy may restrict who can update a `counter_offered` challenge.
This SECURITY DEFINER function verifies involvement (from_user OR to_user) then updates.

```sql
CREATE OR REPLACE FUNCTION counter_challenge(
    p_challenge_id UUID,
    p_new_date     TIMESTAMPTZ,
    p_message      TEXT DEFAULT NULL,
    p_location     TEXT DEFAULT NULL
)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER AS $$
BEGIN
    UPDATE challenges
    SET status                 = 'counter_offered',
        counter_offer_date     = p_new_date,
        counter_offer_message  = p_message,
        counter_offer_location = p_location,
        counter_offer_by       = auth.uid()   -- tracks who sent the counter so the UI shows it correctly
    WHERE id = p_challenge_id
      AND (from_user = auth.uid() OR to_user = auth.uid());

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Challenge not found or you are not a participant';
    END IF;
END;
$$;

GRANT EXECUTE ON FUNCTION counter_challenge(UUID, TIMESTAMPTZ, TEXT, TEXT) TO authenticated;
```

---

## 12. accept_counter_challenge Function (REQUIRED — accepting counter offers)

When a player accepts a counter offer, this moves the counter_offer_date into scheduled_for
and resets the challenge status to 'accepted'.

```sql
CREATE OR REPLACE FUNCTION accept_counter_challenge(
    p_challenge_id UUID
)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER AS $$
BEGIN
    UPDATE challenges
    SET status                 = 'accepted',
        scheduled_for          = counter_offer_date,
        counter_offer_date     = NULL,
        counter_offer_message  = NULL,
        counter_offer_location = NULL
    WHERE id = p_challenge_id
      AND status = 'counter_offered'
      AND (from_user = auth.uid() OR to_user = auth.uid());

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Challenge not found, not counter_offered, or you are not a participant';
    END IF;
END;
$$;

GRANT EXECUTE ON FUNCTION accept_counter_challenge(UUID) TO authenticated;
```

---

## 13. Update `nearby_players` RPC to return tier and gender

The app now filters nearby players by tier safety group (T1-T2, T3-T4, T5-T6).
Update the `nearby_players` function to include `tier` and `gender` in its return type:

```sql
CREATE OR REPLACE FUNCTION nearby_players(user_lat double precision, user_lng double precision, radius_miles double precision DEFAULT 25)
RETURNS TABLE(
    id uuid,
    display_name text,
    sport text,
    rating int,
    avatar_url text,
    distance_miles double precision,
    tier int,
    gender text
) LANGUAGE sql STABLE SECURITY DEFINER AS $$
    SELECT
        p.id,
        p.display_name,
        p.sport,
        p.rating,
        p.avatar_url,
        (
            3959 * acos(
                cos(radians(user_lat)) * cos(radians(l.lat))
                * cos(radians(l.lng) - radians(user_lng))
                + sin(radians(user_lat)) * sin(radians(l.lat))
            )
        ) AS distance_miles,
        p.tier,
        p.gender
    FROM profiles p
    JOIN user_locations l ON l.user_id = p.id
    WHERE p.id != auth.uid()
    AND (
        3959 * acos(
            cos(radians(user_lat)) * cos(radians(l.lat))
            * cos(radians(l.lng) - radians(user_lng))
            + sin(radians(user_lat)) * sin(radians(l.lat))
        )
    ) <= radius_miles
    ORDER BY distance_miles
    LIMIT 50;
$$;
```

Also update `nearest_player` similarly:

```sql
CREATE OR REPLACE FUNCTION nearest_player(user_lat double precision, user_lng double precision)
RETURNS TABLE(
    id uuid,
    display_name text,
    sport text,
    rating int,
    avatar_url text,
    distance_miles double precision,
    tier int,
    gender text
) LANGUAGE sql STABLE SECURITY DEFINER AS $$
    SELECT
        p.id,
        p.display_name,
        p.sport,
        p.rating,
        p.avatar_url,
        (
            3959 * acos(
                cos(radians(user_lat)) * cos(radians(l.lat))
                * cos(radians(l.lng) - radians(user_lng))
                + sin(radians(user_lat)) * sin(radians(l.lat))
            )
        ) AS distance_miles,
        p.tier,
        p.gender
    FROM profiles p
    JOIN user_locations l ON l.user_id = p.id
    WHERE p.id != auth.uid()
    ORDER BY distance_miles
    LIMIT 1;
$$;
```

---

## ⚠️ Note on open_challenges table

The app no longer uses a separate `open_challenges` table.
Open challenges live in the main `challenges` table with `challenge_type = 'open'`.
Do NOT create a separate open_challenges table.
