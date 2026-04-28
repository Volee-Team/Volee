# SQL Regression Probes

Each `.sql` file here is a regression test for a real bug or RPC behavior.
Run via `mcp__supabase__execute_sql` against the live database. Output is a
single result row whose columns are named `*_ok` (should be `true`) or
`*_rejects` (should be `false`). Any deviation = the underlying RPC or
constraint regressed.

## Conventions

- One file per bug or feature surface. Filename = the function or behavior.
- Read-only. Use CTEs / SELECT only — never mutate live data here.
- Comment the bug story at the top so the file documents the regression.

## Adding a new probe

1. Reproduce the bug at the SQL layer (call the RPC, check the constraint, etc.).
2. Write a SELECT that returns boolean columns: `expected_*_ok` and
   `expected_*_rejects`.
3. Run it pre-fix to confirm one column is wrong.
4. Land the fix.
5. Run again — all columns should now be correct.
6. Commit the file.
