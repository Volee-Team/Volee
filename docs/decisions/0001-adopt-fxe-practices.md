# 0001: Adopt the FXE Tennis working practices that fit Volee

Date: 2026-12-09. Requested by John, who shared the FXE practices doc; engineering process, so his call.

## Chosen
Take the parts of FXE Tennis's agent practices that Volee was missing:
- `.claude/agents/deep-reviewer.md` and `.claude/agents/sql-auditor.md`: read-only review agents with a fixed brief and verdict.
- `.claude/hooks/session-start.sh`: prints branch, uncommitted files and every open PR with its files, because several Claude threads work on the repo at once.
- `.claude/hooks/gate.py` extended: production runs only what `main` has (migrations and function deploys are refused while they differ from `origin/main`, with an emergency override), and `supabase db push` / `supabase db reset --linked` are refused.
- CI actions pinned to commit SHAs, enforced by `scripts/ci/check-pinned-actions.sh`.
- The working rules in CLAUDE.md ("Working rules") and this decisions folder.

## Why
Volee already had the core (PR-only, self-merge on green checks with a fresh-agent review, the merge gate, secret scan, migration rules, CI probes that are proven to fail). What was missing were the checks FXE built after real mistakes: production running unmerged code, parallel agents not seeing each other's PRs, and tags in CI that could move under us.

## Rejected
- **`overlap-check.sh` (warn on editing a file in a teammate's PR).** Nobody else has open PRs; the session-start list covers parallel threads. Add it the second time two threads collide.
- **`.claude/team-memory/`.** CLAUDE.md already is the team's shared, reviewed rules file; a second place would drift from it.
- **Prompt and response log hooks.** They store chat text on disk for little gain here.
- **Per-session changelog diaries.** PR descriptions and `git log` already record each change; one active developer.
- **A shared `deep-researcher` agent.** No recurring research work yet.
- **Pinning review agents to the strongest model.** They use the session's model (`model: inherit`) so nothing costs extra without a decision.
- **Gate on "database reset while UI tests run".** UI tests run in CI on a throwaway database, never against a shared one.

## We'd know we were wrong if
- The gate blocks a legitimate production fix more than once (the override should be rare).
- Two threads still collide on the same file without noticing, which means `overlap-check.sh` is needed.
- The review agents miss a bug that a fresh general agent catches, which means the briefs need work.
