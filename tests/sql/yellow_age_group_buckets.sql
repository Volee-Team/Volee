-- Regression probe for yellow_age_group(date).
--
-- Pins the SQL bucket boundaries so the Swift `Profile.yellowAgeGroup`
-- helper and the server-side ladder-bucket query agree. The two MUST
-- mirror each other - if a kid's age maps to "14U" on the client but
-- "16U" on the server, their rank would compute against one ladder and
-- display on another.
--
-- Boundaries (current-age, anchored on today's date):
--   age <  12 -> '12U'
--   age 12-13 -> '14U'
--   age 14-15 -> '16U'
--   age 16-17 -> '18U'
--   age >= 18 -> NULL  (adults are bucketed by NTRP, not age)
--   DOB NULL  -> NULL
--
-- Swift counterpart: VoleeTests/SmokeTests.swift → YellowAgeGroupTests.
--
-- Run via: mcp__supabase__execute_sql with the body of this file.

WITH cases AS (
    SELECT 5  AS years_ago, '12U' AS expected UNION ALL
    SELECT 11,                '12U'           UNION ALL
    SELECT 12,                '14U'           UNION ALL
    SELECT 13,                '14U'           UNION ALL
    SELECT 14,                '16U'           UNION ALL
    SELECT 15,                '16U'           UNION ALL
    SELECT 16,                '18U'           UNION ALL
    SELECT 17,                '18U'           UNION ALL
    SELECT 18,                NULL            UNION ALL
    SELECT 30,                NULL
), results AS (
    SELECT
        c.years_ago,
        c.expected,
        public.yellow_age_group((CURRENT_DATE - (c.years_ago * INTERVAL '1 year'))::date) AS actual
    FROM cases c
)
SELECT
    years_ago,
    expected,
    actual,
    (actual IS NOT DISTINCT FROM expected) AS pass,
    CASE WHEN actual IS NOT DISTINCT FROM expected
         THEN 'PASS'
         ELSE 'FAIL: age ' || years_ago || ' should bucket to ' || COALESCE(expected, 'NULL')
              || ' but got ' || COALESCE(actual, 'NULL')
    END AS verdict
FROM results
ORDER BY years_ago;

-- Defensive cases: NULL input + literal boundaries.
SELECT
    'NULL DOB returns NULL' AS scenario,
    public.yellow_age_group(NULL) IS NULL AS pass;
