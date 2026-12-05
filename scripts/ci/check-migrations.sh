#!/usr/bin/env bash
# check-migrations.sh: committed migrations are never edited, and new ones
# are named so the Supabase CLI applies them once, in order.
#
#   bash scripts/ci/check-migrations.sh [BASE]     # BASE defaults to origin/main
#
# 1. A migration that exists on BASE is never modified, deleted or renamed.
#    It may already be on production, so it can only be superseded by a new
#    migration. The one exception is a move into supabase/migrations_archive/
#    with identical content (the move that set up the baseline).
# 2. A new migration is named YYYYMMDDHHMMSS_name.sql (lowercase name). The
#    CLI records a migration by the digits before the first underscore, so the
#    old YYYY_MM_DD_name.sql form gives every file the same version, "2026".
# 3. No two migrations share a version.
# 4. A new migration sorts after every migration already on BASE. Production
#    refuses an older version than its newest unless forced, and a forced one
#    runs in a different order there than in every local and CI replay.
set -u
cd "$(git rev-parse --show-toplevel)" || exit 2
BASE=${1:-${MIGRATION_BASE:-origin/main}}
DIR=supabase/migrations
FAIL=0

if ! git rev-parse --verify --quiet "$BASE^{commit}" >/dev/null; then
  if [ -n "${GITHUB_ACTIONS:-}" ]; then echo "::error::No $BASE in this checkout; fetch it (fetch-depth: 0)."; exit 1; fi
  echo "(no $BASE here, so nothing to compare against; skipped)"; exit 0
fi

# 1. Existing migrations are immutable.
while IFS=$'\t' read -r status a b; do
  [ -n "$status" ] || continue
  case $a in "$DIR"/*|supabase/migrations_archive/*) ;; *) continue;; esac
  case $status in
    R100) case $b in supabase/migrations_archive/*) continue;; esac ;;
  esac
  echo "::error::$a was changed ($status${b:+ -> $b}). A committed migration may already be on production: add a new migration instead of editing it."
  FAIL=1
done < <(git diff --name-status -M100% --diff-filter=MDR "$BASE"...HEAD -- "$DIR/" supabase/migrations_archive/)
# Type changes and copies over an existing name count as edits too.
while IFS=$'\t' read -r status a; do
  [ -n "$status" ] || continue
  echo "::error::$a was changed ($status). Add a new migration instead."; FAIL=1
done < <(git diff --name-status --diff-filter=T "$BASE"...HEAD -- "$DIR/")

# Newest version already on BASE. Old-style files count as their date at 00:00:00.
version_of() {  # basename -> 14-digit version, or empty
  local b=$1
  if [[ $b =~ ^([0-9]{14})_ ]]; then echo "${BASH_REMATCH[1]}"
  elif [[ $b =~ ^([0-9]{4})_([0-9]{2})_([0-9]{2})_ ]]; then echo "${BASH_REMATCH[1]}${BASH_REMATCH[2]}${BASH_REMATCH[3]}000000"
  fi
}
newest=""
while IFS= read -r f; do
  v=$(version_of "$(basename "$f")")
  [ -n "$v" ] && [[ $v > $newest ]] && newest=$v
done < <(git ls-tree -r --name-only "$BASE" -- "$DIR/" "supabase/migrations_archive/")

# 2 and 4. New files: right name, newer than BASE.
for f in "$DIR"/*.sql; do
  [ -e "$f" ] || continue
  b=$(basename "$f")
  git cat-file -e "$BASE:$DIR/$b" 2>/dev/null && continue
  if ! [[ $b =~ ^[0-9]{14}_[a-z0-9_]+\.sql$ ]]; then
    echo "::error::$b: name new migrations YYYYMMDDHHMMSS_name.sql (UTC time, lowercase name), e.g. $(date -u +%Y%m%d%H%M%S)_add_thing.sql."
    FAIL=1; continue
  fi
  v=${b%%_*}
  if [ -n "$newest" ] && ! [[ $v > $newest ]]; then
    echo "::error::$b is not newer than the newest migration on $BASE ($newest). Rename it to the current UTC time before it merges."
    FAIL=1
  fi
done

# 3. Unique versions among new-style files (old-style files all read "2026"
#    and are left alone: they predate the rule and are never replayed).
dups=$(ls "$DIR" 2>/dev/null | grep -E '^[0-9]{14}_' | cut -d_ -f1 | sort | uniq -d)
for v in $dups; do
  echo "::error::Two migrations share version $v:"; ls "$DIR"/"${v}"_*.sql; FAIL=1
done

[ "$FAIL" -eq 0 ] && echo "Migrations OK: none edited, new ones named and ordered (newest on $BASE: ${newest:-none})." || exit 1
