# Volee — SQL Migrations (Run Before TestFlight)

Run all of these in the **Supabase SQL Editor** in order.
All statements use IF NOT EXISTS / IF EXISTS so they're safe to re-run.

---

## 1. Profiles Table

```sql
ALTER TABLE profiles ADD COLUMN IF NOT EXISTS utr double precision;
ALTER TABLE profiles ADD COLUMN IF NOT EXISTS age_range text;
ALTER TABLE profiles ADD COLUMN IF NOT EXISTS city text;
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

-- Update status constraint to include counter_offered
ALTER TABLE challenges DROP CONSTRAINT IF EXISTS challenges_status_check;
ALTER TABLE challenges ADD CONSTRAINT challenges_status_check
  CHECK (status IN ('pending', 'accepted', 'declined', 'completed', 'counter_offered'));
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

## ✅ Run Order

1. Profiles columns
2. Challenges columns + constraint
3. Matches column
4. Indexes
5. RLS — Challenges
6. RLS — Profiles

**Paste each block into the Supabase SQL editor and hit Run. All safe to re-run.**

---

## ⚠️ Note on open_challenges table

The app no longer uses a separate `open_challenges` table.
Open challenges live in the main `challenges` table with `challenge_type = 'open'`.
Do NOT create a separate open_challenges table.
