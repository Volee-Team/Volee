-- Glicko-2 math functions (pure compute, no side effects).
--
-- Reference: Glickman, M. E. (2013). "Example of the Glicko-2 system."
-- http://www.glicko.net/glicko/glicko2.pdf
--
-- Conventions:
--   - Internal scale is Glickman's 1500-baseline. The math operates on
--     rating DELTAS (mu - mu_j), so callers can pass ratings on any
--     consistent scale; only the absolute interpretation of mu shifts.
--     Volee uses 100-700 directly - the resulting deltas are correct.
--   - RD is in rating-point units (same as the rating column).
--   - Volatility is unitless.
--   - System constant tau (rating volatility constraint) = 0.5.
--   - Opponents are passed as a jsonb array:
--       [{"rating":n,"rd":n,"score":n}, ...]
--     score: 1 = win, 0 = loss, 0.5 = draw.
--
-- Per-match continuous use: pass a single-element opponents array. The
-- math degenerates correctly to a single-match update; volatility math
-- is slightly noisier than the batched-period variant Glickman
-- recommends, but acceptable for sub-10k-player ladders.
--
-- Postgres identifier case-folding gotcha: this file's earlier version
-- used v_A / v_B / v_C alongside v_a, which Postgres treats as
-- duplicate declarations (identifiers are case-insensitive unless
-- quoted). The Illinois iteration brackets are v_ia / v_ib / v_ic
-- with f-values v_fa / v_fb / v_fc.
--
-- VALIDATION: glicko2_glickman_worked_example_test() reproduces the
-- numerical example from section 4 of Glickman 2013 and asserts the
-- published expected outputs (1464.06, 151.52, 0.05999). Canonical
-- regression probe lives at tests/sql/glicko2_glickman_worked_example.sql.

-- -----------------------------------------------------------------------
-- Helper: f(x) used by the volatility iteration (Glickman eq. 9).
-- -----------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.glicko2_f(
    x   numeric,     -- iteration variable
    a   numeric,     -- ln(sigma^2) where sigma is current volatility
    d2  numeric,     -- delta^2
    p2  numeric,     -- phi^2 (phi = RD in Glicko-2 units)
    v   numeric,     -- estimated variance
    tau numeric      -- system constant (0.5)
) RETURNS numeric
LANGUAGE sql IMMUTABLE
SET search_path TO 'public'
AS $function$
  -- f(x) = e^x * (d2 - p2 - v - e^x) / [2 * (p2 + v + e^x)^2]
  --        - (x - a) / tau^2
  SELECT (exp(x) * (d2 - p2 - v - exp(x)))
         / (2.0 * (p2 + v + exp(x)) ^ 2)
         - (x - a) / (tau * tau);
$function$;

-- -----------------------------------------------------------------------
-- Main update: given a player's current (rating, RD, volatility) and a
-- list of opponents they faced in this period (rating, RD, score for
-- each), produce the player's new (rating, RD, volatility).
-- -----------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.glicko2_update_after_period(
    p_rating    numeric,
    p_rd        numeric,
    p_vol       numeric,
    p_opponents jsonb
)
RETURNS TABLE(new_rating numeric, new_rd numeric, new_vol numeric)
LANGUAGE plpgsql IMMUTABLE
SET search_path TO 'public'
AS $function$
DECLARE
    v_tau      CONSTANT numeric := 0.5;
    v_eps      CONSTANT numeric := 0.000001;
    v_scale    CONSTANT numeric := 173.7178;  -- = 400 / ln(10), Glickman

    -- Step 2: convert to (mu, phi)
    v_mu       numeric;
    v_phi      numeric;
    v_phi2     numeric;

    -- Step 3 + 4 accumulators
    v_sum_v    numeric := 0;   -- denominator of v
    v_sum_d    numeric := 0;   -- delta numerator
    v_v        numeric;        -- estimated variance
    v_delta    numeric;        -- estimated improvement
    v_delta2   numeric;

    -- Opponent loop locals
    v_opp      jsonb;
    v_or       numeric;        -- opponent rating
    v_ord      numeric;        -- opponent RD
    v_os       numeric;        -- opponent score (from player's POV)
    v_omu      numeric;
    v_ophi     numeric;
    v_g        numeric;        -- g(phi_j) per Glickman eq. 4
    v_e        numeric;        -- E(mu, mu_j, phi_j) per eq. 5

    -- Step 5: volatility iteration via Illinois method
    -- v_a = Glickman's a = ln(sigma^2). v_ia/b/c are the bracketed
    -- iteration points; v_fa/b/c are the f values at those points.
    v_a        numeric;
    v_ia       numeric;
    v_ib       numeric;
    v_ic       numeric;
    v_fa       numeric;
    v_fb       numeric;
    v_fc       numeric;
    v_k        int;
    v_iter     int := 0;

    -- Step 6-8
    v_new_vol  numeric;
    v_phi_star numeric;
    v_new_phi  numeric;
    v_new_mu   numeric;
BEGIN
    -- Step 2: Scale player into Glicko-2 internal units (mu, phi).
    v_mu   := (p_rating - 1500.0) / v_scale;
    v_phi  := p_rd / v_scale;
    v_phi2 := v_phi * v_phi;

    -- Steps 3+4 (combined accumulation): for each opponent compute the
    -- pairwise g, E and add their contributions to v and delta sums.
    FOR v_opp IN SELECT * FROM jsonb_array_elements(p_opponents)
    LOOP
        v_or  := (v_opp ->> 'rating')::numeric;
        v_ord := (v_opp ->> 'rd')::numeric;
        v_os  := (v_opp ->> 'score')::numeric;

        v_omu  := (v_or - 1500.0) / v_scale;
        v_ophi := v_ord / v_scale;

        -- g(phi_j) = 1 / sqrt(1 + 3 * phi_j^2 / pi^2)
        v_g := 1.0 / sqrt(1.0 + 3.0 * v_ophi * v_ophi / (pi() * pi()));
        -- E = 1 / (1 + exp(-g * (mu - mu_j)))
        v_e := 1.0 / (1.0 + exp(-v_g * (v_mu - v_omu)));

        v_sum_v := v_sum_v + v_g * v_g * v_e * (1.0 - v_e);
        v_sum_d := v_sum_d + v_g * (v_os - v_e);
    END LOOP;

    -- v = 1 / sum_v (Glickman eq. 7)
    v_v := 1.0 / v_sum_v;
    -- delta = v * sum_d (eq. 8)
    v_delta  := v_v * v_sum_d;
    v_delta2 := v_delta * v_delta;

    -- Step 5: Determine new volatility sigma' via Illinois method.
    v_a  := ln(p_vol * p_vol);
    v_ia := v_a;

    -- Bracketing: pick v_ib such that f(v_ia) and f(v_ib) straddle zero.
    IF v_delta2 > v_phi2 + v_v THEN
        v_ib := ln(v_delta2 - v_phi2 - v_v);
    ELSE
        v_k := 1;
        LOOP
            EXIT WHEN public.glicko2_f(v_a - v_k * v_tau, v_a, v_delta2, v_phi2, v_v, v_tau) >= 0;
            v_k := v_k + 1;
            EXIT WHEN v_k > 100;  -- defensive: should never reach
        END LOOP;
        v_ib := v_a - v_k * v_tau;
    END IF;

    v_fa := public.glicko2_f(v_ia, v_a, v_delta2, v_phi2, v_v, v_tau);
    v_fb := public.glicko2_f(v_ib, v_a, v_delta2, v_phi2, v_v, v_tau);

    -- Illinois iteration
    LOOP
        EXIT WHEN abs(v_ib - v_ia) <= v_eps;
        v_iter := v_iter + 1;
        EXIT WHEN v_iter > 100;  -- defensive

        v_ic := v_ia + (v_ia - v_ib) * v_fa / (v_fb - v_fa);
        v_fc := public.glicko2_f(v_ic, v_a, v_delta2, v_phi2, v_v, v_tau);

        IF v_fc * v_fb <= 0 THEN
            v_ia := v_ib;
            v_fa := v_fb;
        ELSE
            v_fa := v_fa / 2.0;
        END IF;
        v_ib := v_ic;
        v_fb := v_fc;
    END LOOP;

    v_new_vol := exp(v_ia / 2.0);

    -- Step 6: pre-rating phi*
    v_phi_star := sqrt(v_phi2 + v_new_vol * v_new_vol);

    -- Step 7: new phi' and mu'
    v_new_phi := 1.0 / sqrt(1.0 / (v_phi_star * v_phi_star) + 1.0 / v_v);
    v_new_mu  := v_mu + v_new_phi * v_new_phi * v_sum_d;

    -- Step 8: convert back to rating-point units
    new_rating := v_scale * v_new_mu + 1500.0;
    new_rd     := v_scale * v_new_phi;
    new_vol    := v_new_vol;
    RETURN NEXT;
END;
$function$;

-- -----------------------------------------------------------------------
-- Regression test: Glickman 2013 worked example.
--   Input:  player (1500, 200, 0.06), 3 opponents:
--             { 1400, 30,  win  }
--             { 1550, 100, loss }
--             { 1700, 300, loss }
--   Expected output: rating ~= 1464.06, RD ~= 151.52, vol ~= 0.05999
-- -----------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.glicko2_glickman_worked_example_test()
RETURNS TABLE(
    rating_ok        boolean,
    rd_ok            boolean,
    vol_ok           boolean,
    actual_rating    numeric,
    actual_rd        numeric,
    actual_vol       numeric,
    expected_rating  numeric,
    expected_rd      numeric,
    expected_vol     numeric
)
LANGUAGE plpgsql IMMUTABLE
SET search_path TO 'public'
AS $function$
DECLARE
    v_result record;
BEGIN
    SELECT * INTO v_result
      FROM public.glicko2_update_after_period(
        1500, 200, 0.06,
        '[
          {"rating":1400,"rd":30,"score":1},
          {"rating":1550,"rd":100,"score":0},
          {"rating":1700,"rd":300,"score":0}
        ]'::jsonb
      );

    expected_rating := 1464.06;
    expected_rd     := 151.52;
    expected_vol    := 0.05999;

    actual_rating := v_result.new_rating;
    actual_rd     := v_result.new_rd;
    actual_vol    := v_result.new_vol;

    rating_ok := abs(actual_rating - expected_rating) < 0.10;
    rd_ok     := abs(actual_rd     - expected_rd)     < 0.10;
    vol_ok    := abs(actual_vol    - expected_vol)    < 0.0001;

    RETURN NEXT;
END;
$function$;
