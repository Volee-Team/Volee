# SQL Regression Probes

Each `.sql` file here is a regression test for a real bug or RPC behavior.
Run via `mcp__supabase__execute_sql` against the live database. Output is a
single result row whose columns are named `*_ok` (should be `true`) or
`*_rejects` (should be `false`). Any deviation = the underlying RPC or
constraint regressed.

## Conventions

- One file per bug or feature surface. Filename = the function or behavior.
- Read-only. Use CTEs / SELECT only - never mutate live data here.
- Comment the bug story at the top so the file documents the regression.

## Adding a new probe

1. Reproduce the bug at the SQL layer (call the RPC, check the constraint, etc.).
2. Write a SELECT that returns boolean columns: `expected_*_ok` and
   `expected_*_rejects`.
3. Run it pre-fix to confirm one column is wrong.
4. Land the fix.
5. Run again - all columns should now be correct.
6. Commit the file.

## Probes that run in CI (`runs-in: ci`)

A probe whose first lines contain `runs-in: ci` runs on every PR against a
fresh local database (`supabase db reset`, job `db` in `.github/workflows/db.yml`),
through `tests/run-probes.sh`. These follow a stricter convention:

- They may write, but only inside a transaction they roll back (`.sql`), or
  with fixed throwaway ids they delete at the end (`.sh` race tests).
- Every check prints a row or line reading `PASS` or `FAIL`. A probe that
  prints no `PASS`, prints `FAIL`, or hits an SQL `ERROR` is red.
- Expected answers come from the rule (CLAUDE.md, HANDOFF.md), worked out
  before running, never copied from what the code currently returns.
- Before trusting a new probe, make it fail once: put the old broken code back
  (or break the rule in the fixture) and watch the rows you predicted go red.

Run them locally: `supabase start && supabase db reset && bash tests/run-probes.sh`.
The other probes here still read production by hand, as described above.
