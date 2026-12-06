#!/usr/bin/env bash
# Proves check-migrations.sh goes red on each rule it enforces, in a
# throwaway repo whose "main" holds one old-style and one new-style migration.
#
#   bash scripts/ci/tests/check-migrations-test.sh
set -u
ROOT=$(cd "$(dirname "$0")/../../.." && pwd)
FAILS=0

run_case() {  # NAME EXPECT(red|green) SHELL-SNIPPET (runs in the branch)
  local name=$1 expect=$2 snippet=$3 dir rc
  dir=$(mktemp -d)
  (
    cd "$dir" && git init -q -b main && git config user.email t@t && git config user.name t
    mkdir -p scripts/ci supabase/migrations
    cp "$ROOT/scripts/ci/check-migrations.sh" scripts/ci/
    echo "select 1;" > supabase/migrations/2026_11_18_old_style.sql
    echo "select 2;" > supabase/migrations/20261201120000_new_style.sql
    git add -A && git commit -qm base && git checkout -qb work
    eval "$snippet"
    git add -A && git commit -qm change --allow-empty
  ) >/dev/null 2>&1
  ( cd "$dir" && bash scripts/ci/check-migrations.sh main >/dev/null 2>&1 ); rc=$?
  rm -rf "$dir"
  if { [ "$expect" = red ] && [ $rc -ne 0 ]; } || { [ "$expect" = green ] && [ $rc -eq 0 ]; }; then
    echo "  ok    $name ($expect)"
  else
    echo "  FAIL  $name: expected $expect, check exited $rc"; FAILS=1
  fi
}

run_case "no change"                       green ":"
run_case "new migration, right name"       green "echo 'select 3;' > supabase/migrations/20261205010203_add_x.sql"
run_case "edit an old-style migration"     red   "echo '-- edit' >> supabase/migrations/2026_11_18_old_style.sql"
run_case "edit a new-style migration"      red   "echo '-- edit' >> supabase/migrations/20261201120000_new_style.sql"
run_case "delete a migration"              red   "git rm -q supabase/migrations/2026_11_18_old_style.sql"
run_case "rename within migrations/"       red   "git mv supabase/migrations/2026_11_18_old_style.sql supabase/migrations/20261205000000_old_style.sql"
run_case "move unchanged into the archive" green "mkdir -p supabase/migrations_archive && git mv supabase/migrations/2026_11_18_old_style.sql supabase/migrations_archive/"
run_case "move into archive, edited"       red   "mkdir -p supabase/migrations_archive && git mv supabase/migrations/2026_11_18_old_style.sql supabase/migrations_archive/ && echo '-- edit' >> supabase/migrations_archive/2026_11_18_old_style.sql"
run_case "new old-style name"              red   "echo 'select 3;' > supabase/migrations/2026_12_05_add_x.sql"
run_case "new name with capitals"          red   "echo 'select 3;' > supabase/migrations/20261205010203_AddX.sql"
run_case "older than main's newest"        red   "echo 'select 3;' > supabase/migrations/20261130000000_late.sql"
run_case "older than an old-style date"    red   "echo 'select 3;' > supabase/migrations/20261117235959_late.sql"
run_case "two new share a version"         red   "echo a > supabase/migrations/20261205010203_a.sql; echo b > supabase/migrations/20261205010203_b.sql"

[ $FAILS -eq 0 ] && echo "check-migrations: every rule goes red on its case." || exit 1
