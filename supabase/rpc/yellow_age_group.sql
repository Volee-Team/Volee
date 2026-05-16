-- Yellow-ball ladders split by USTA age group (Tara 2026-05-14).
--
-- Before: T5 + T6 players were on a single per-city/gender ladder. A
-- 10-year-old T5 played the same ladder as a 17-year-old T5.
--
-- After: T5 + T6 ladders are bucketed by age group too. Each
-- (city, gender, tier, age_group) is its own ladder.
--
-- Age group is DERIVED FROM date_of_birth on every read - not stored.
-- The pre-existing `profiles.age_group` column is now deprecated /
-- denormalized; no migration of its values is needed. All bucket
-- comparisons go through `yellow_age_group(date_of_birth)`.
--
-- Bucket rule (current-age, NOT USTA-EOY convention):
--   age <  12 -> '12U'
--   age 12-13 -> '14U'
--   age 14-15 -> '16U'
--   age 16-17 -> '18U'
--   age >= 18 -> NULL  (adults are bucketed by NTRP, not age)
--   DOB NULL  -> NULL  (will bucket with adults; surfaced as "Unknown")
--
-- Cross-age challenges still allowed for FRIENDS (the existing junior
-- friends-gate rule, see CLAUDE.md → Safety Rules → Challenge
-- eligibility). The split only affects ladder POSITION + discovery
-- visibility - a 14U friend can still challenge a 16U friend.

-- -----------------------------------------------------------------------
-- Helper: derive the yellow age group from a date of birth.
-- STABLE (not IMMUTABLE) because the result depends on CURRENT_DATE.
-- -----------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.yellow_age_group(p_dob date)
RETURNS text
LANGUAGE sql STABLE
SET search_path TO 'public'
AS $function$
  SELECT CASE
    WHEN p_dob IS NULL                                            THEN NULL
    WHEN AGE(CURRENT_DATE, p_dob) < INTERVAL '12 years'           THEN '12U'
    WHEN AGE(CURRENT_DATE, p_dob) < INTERVAL '14 years'           THEN '14U'
    WHEN AGE(CURRENT_DATE, p_dob) < INTERVAL '16 years'           THEN '16U'
    WHEN AGE(CURRENT_DATE, p_dob) < INTERVAL '18 years'           THEN '18U'
    ELSE NULL  -- 18+ adult, no yellow age group
  END;
$function$;

