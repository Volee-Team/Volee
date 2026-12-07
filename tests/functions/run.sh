#!/usr/bin/env bash
# Edge function tests: every supabase/functions/* handler, run in Deno with a
# fake Supabase, a fake APNs and a fake Apple (see harness.ts). No network,
# no secrets. Usage: bash tests/functions/run.sh [test files...]
set -euo pipefail
cd "$(dirname "$0")/../.."
files=("$@"); [ ${#files[@]} -gt 0 ] || files=(tests/functions/*_test.ts)
exec deno test --quiet --import-map=tests/functions/import_map.json \
  --allow-env --allow-read --allow-write="${TMPDIR:-/tmp}" --allow-run=openssl "${files[@]}"
