-- ml_shadow_forecasts.sql — the shadow-mode model (2026_09_25_ml_shadow_forecasts.sql)
--
-- Read-only. Every column should be true.
--   * the database's logistic regression equals sklearn's answer for a fixed
--     feature row (expected value computed by Volee-ML on 2026-09-25 with model
--     lr-5cc0cb7aa8; re-generate this probe when a new model is published);
--   * the score reader handles Volee's formats, including loser-first scores;
--   * players can't read the tables or call the internals.
select
  abs(public.ml_predict((select spec from ml_models where version = 'lr-5cc0cb7aa8'),
      '{"glicko_prob": 0.5580404816787954, "margin_prob": 0.5619357337414251, "rating_diff": 42.27000765408593, "rd_a": 64.77420115037356, "rd_b": 67.83036393740264, "experience_diff": 0.9985288301111268, "rest_days_a": 1.9459101490553132, "rest_days_b": 2.0794415416798357, "form_diff": 0.0, "games_share_diff": 0.0151315065478155, "momentum_diff": 72.05485279478034, "h2h_edge": 0.0, "h2h_meetings": 0.0, "age_a": 33.8, "age_b": 25.2, "is_womens": 1.0}'::jsonb) - 0.5226691279645523) < 1e-6                                   as predict_matches_sklearn_ok,
  (select (winner_games, loser_games) = (10, 10) from public.ml_score_games('6-4, 3-6, 10-8')) as match_tiebreak_one_game_ok,
  (select (winner_games, loser_games) = (13, 9) from public.ml_score_games('6-2, 6-7 (5-7), [10-5]')) as bracket_tiebreak_ok,
  (select (winner_games, loser_games) = (12, 7) from public.ml_score_games('4-6, 3-6'))          as loser_first_score_ok,
  not has_table_privilege('authenticated', 'public.ml_forecasts', 'SELECT')    as forecasts_hidden_ok,
  not has_table_privilege('anon', 'public.ml_models', 'SELECT')                as model_hidden_ok,
  not has_function_privilege('authenticated', 'public.ml_record_forecast(uuid)', 'EXECUTE') as internals_locked_ok,
  (select count(*) = 1 from ml_models where active)                          as one_active_model_ok;
