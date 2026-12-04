# ML win-chance forecasts (shadow mode)

Added 2026-09-25. The match-forecasting model from
[Volee-ML](https://github.com/jdsouz07/Volee-ML) runs inside Volee's database,
**invisibly**. It never changes matchmaking, ratings, the ladder or anything
players see. It exists to measure, on real club matches, whether the model
and the margin-aware rating beat Volee's Glicko-2 before anyone decides to
show them.

## What it does

| When | What happens |
|---|---|
| A singles challenge becomes **accepted** | A row goes into `ml_forecasts`: Glicko-2's chance the challenger wins, the model's chance, the margin-aware Glicko chance, and every feature, frozen at that moment. |
| The match is **reported** | The forecast is resolved with the winner. Both players' shadow margin-aware ratings (`ml_shadow_ratings`) and a rating snapshot (`ml_rating_history`) are updated. |

* **Scope:** the model only runs for adult singles, where both players have an NTRP.
  Junior and cross-bracket challenges still get a row with Glicko's number only,
  marked by `scope`.
* **No backfill.** Profiles hold today's ratings, so scoring past matches with
  them would leak the future. The record starts 2026-09-25.
* **Safety:** every table is service-role only. Triggers catch their own errors,
  so a bug here can never block a challenge or a score report.

## Reading the results

Admins can call `admin_ml_scoreboard()`. It returns counts, log loss and accuracy
for Glicko, the margin-aware Glicko and the model, on resolved **real-player**
adult matches. Test accounts are recorded but excluded. Lower log loss is
better, and a coin flip scores 0.693. Don't read much into it before a
few hundred matches.

```sql
select public.admin_ml_scoreboard();   -- as an admin, or run as service role
```

## Shipping a new model

In Volee-ML, retrain, then run `python -m volee_ml.publish > supabase/migrations/<date>_ml_model_vN.sql`
and apply it. The new version becomes active, and old forecasts keep the id of the
model that made them. Update `tests/sql/ml_shadow_forecasts.sql` with the new
version's expected value.

## Files

* `supabase/migrations/2026_09_25_ml_shadow_forecasts.sql`: tables, feature
  computation, triggers, scoreboard
* `supabase/migrations/2026_09_25_ml_model_v1.sql`: the model's numbers (generated)
* `tests/sql/ml_shadow_forecasts.sql`: probe: SQL prediction equals sklearn,
  score parsing, access locked
