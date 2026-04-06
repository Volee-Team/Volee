# Volee SQL Migrations Required

Run these SQL commands in Supabase to set up the database schema for all new features.

## Profiles Table - Add Missing Columns

```sql
ALTER TABLE profiles ADD COLUMN IF NOT EXISTS utr double precision;
ALTER TABLE profiles ADD COLUMN IF NOT EXISTS age_range text;
ALTER TABLE profiles ADD COLUMN IF NOT EXISTS city text;
```

## Challenges Table - Add Match Format & Counter Offer Support

```sql
ALTER TABLE challenges ADD COLUMN IF NOT EXISTS match_format text;
ALTER TABLE challenges ADD COLUMN IF NOT EXISTS counter_offer_date timestamptz;
ALTER TABLE challenges ADD COLUMN IF NOT EXISTS counter_offer_message text;

-- Update status check constraint to include 'counter_offered'
ALTER TABLE challenges DROP CONSTRAINT IF EXISTS challenges_status_check;
ALTER TABLE challenges ADD CONSTRAINT challenges_status_check
  CHECK (status IN ('pending', 'accepted', 'declined', 'completed', 'counter_offered'));
```

## Matches Table - Add Ranked/Unranked Support

```sql
ALTER TABLE matches ADD COLUMN IF NOT EXISTS is_ranked boolean DEFAULT true;
```

## Open Challenges Table - NEW

```sql
CREATE TABLE IF NOT EXISTS open_challenges (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  from_user uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  poster_name text NOT NULL,
  sport text NOT NULL,
  message text,
  match_format text,
  scheduled_for timestamptz,
  location_name text,
  location_lat double precision,
  location_lng double precision,
  radius_miles double precision NOT NULL DEFAULT 25,
  status text NOT NULL DEFAULT 'open' CHECK (status IN ('open', 'claimed', 'cancelled')),
  claimed_by uuid REFERENCES auth.users(id) ON DELETE SET NULL,
  distance_miles double precision,
  created_at timestamptz DEFAULT now()
);

CREATE INDEX idx_open_challenges_status ON open_challenges(status);
CREATE INDEX idx_open_challenges_from_user ON open_challenges(from_user);
CREATE INDEX idx_open_challenges_created ON open_challenges(created_at DESC);

-- Row Level Security
ALTER TABLE open_challenges ENABLE ROW LEVEL SECURITY;

CREATE POLICY "Users can insert own open challenges"
  ON open_challenges FOR INSERT
  WITH CHECK (auth.uid() = from_user);

CREATE POLICY "Users can view open challenges"
  ON open_challenges FOR SELECT
  USING (true);

CREATE POLICY "Users can update own open challenges"
  ON open_challenges FOR UPDATE
  USING (auth.uid() = from_user);

CREATE POLICY "Users can delete own open challenges"
  ON open_challenges FOR DELETE
  USING (auth.uid() = from_user);
```

## Run Order

1. Profiles table updates (add columns)
2. Challenges table updates (add columns + update constraint)
3. Matches table updates (add is_ranked)
4. Open challenges table creation (full table + RLS)

**User should run all of these in Supabase SQL editor before testing the app.**
