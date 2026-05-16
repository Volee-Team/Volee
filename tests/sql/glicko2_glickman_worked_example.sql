-- Regression probe for the Glicko-2 math.
--
-- Reproduces the worked example from section 4 of Glickman (2013),
-- "Example of the Glicko-2 system":
--   http://www.glicko.net/glicko/glicko2.pdf
--
-- Input:
--   Player: rating=1500, RD=200, volatility=0.06
--   Three matches in the period:
--     vs (1400, RD=30)  -> player won
--     vs (1550, RD=100) -> player lost
--     vs (1700, RD=300) -> player lost
--
-- Expected output (Glickman, sec. 4 final values):
--   new_rating ~= 1464.06
--   new_RD     ~= 151.52
--   new_vol    ~= 0.05999
--
-- This file is the canonical test of glicko2_update_after_period. If
-- ANY change to the math function breaks the expected outputs (within
-- the 0.10 / 0.10 / 0.0001 tolerances baked into the function below),
-- we've broken Glicko-2 itself. Do not adjust the tolerances - if a
-- change here requires loosening them, the math is wrong.
--
-- Run via: mcp__supabase__execute_sql with the body of this file.

SELECT
    rating_ok,
    rd_ok,
    vol_ok,
    actual_rating,
    actual_rd,
    actual_vol,
    expected_rating,
    expected_rd,
    expected_vol,
    CASE WHEN rating_ok AND rd_ok AND vol_ok
         THEN 'PASS'
         ELSE 'FAIL - math diverges from Glickman 2013 published values'
    END AS verdict
FROM public.glicko2_glickman_worked_example_test();
