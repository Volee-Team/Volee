#!/usr/bin/env bash
# Run the database probes against a local, freshly reset Supabase and print
# one red/green table. CI runs this after `supabase db reset` on every PR.
#
#   supabase start && supabase db reset && bash tests/run-probes.sh
#
# A probe takes part when its first lines say `runs-in: ci`. The rest of
# tests/sql/ still reads production by hand (see tests/sql/README.md) until it
# is converted; they are listed at the end so the gap stays visible.
#
# A .sql probe passes when it prints at least one PASS and no FAIL, and psql
# reports no ERROR. A .sh probe (race test) passes when it prints PASS lines
# and no FAIL. Silence is a failure, not a pass.
set -uo pipefail
cd "$(dirname "$0")/.." || exit 2
export DB_URL=${DB_URL:-postgresql://postgres:postgres@127.0.0.1:54322/postgres}
# Local only: these probes write (rolled back, or throwaway rows) and lock
# tables. Production is never a target.
case $DB_URL in *@127.0.0.1:*|*@localhost:*) ;; *)
  [ "${PROBES_ALLOW_REMOTE:-}" = 1 ] || { echo "Refusing a non-local database: $DB_URL"; exit 2; } ;;
esac
psql "$DB_URL" -X -Atc 'select 1' >/dev/null 2>&1 || { echo "Local Postgres is not up at $DB_URL. Run: supabase start"; exit 2; }

ci_probe() { head -5 "$1" | grep -q 'runs-in: ci'; }
FAILED=0 TOTAL=0 LIVE=()

for f in tests/sql/*.sql tests/sql/*.sh; do
  [ -f "$f" ] || continue
  name=$(basename "$f")
  if ! ci_probe "$f"; then LIVE+=("$name"); continue; fi
  case $f in
    *.sql) out=$(psql "$DB_URL" -X -v ON_ERROR_STOP=1 -f "$f" 2>&1) ;;
    *.sh)  out=$(bash "$f" 2>&1) ;;
  esac
  n=$(grep -c 'PASS' <<<"$out")
  if grep -q 'FAIL' <<<"$out"; then
    echo "  FAIL  $name"; grep 'FAIL' <<<"$out" | sed 's/^/          /'; FAILED=1
  elif grep -qiE 'ERROR:|server closed' <<<"$out"; then
    echo "  ERROR $name"; grep -iE 'ERROR:|server closed' <<<"$out" | head -3 | sed 's/^/          /'; FAILED=1
  elif [ "$n" -eq 0 ]; then
    echo "  EMPTY $name (no checks ran)"; FAILED=1
  else
    echo "  ok    $name ($n checks)"; TOTAL=$((TOTAL + n))
  fi
done

echo ""
echo "TOTAL: $TOTAL checks. Not yet run in CI (read production by hand): ${#LIVE[@]} probes."
[ "$FAILED" -eq 0 ] && echo "All probes green." || echo "Probes RED. See above."
exit $FAILED
