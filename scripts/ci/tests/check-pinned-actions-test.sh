#!/usr/bin/env bash
# Proves check-pinned-actions.sh goes red on a tag or branch ref and stays
# green on a SHA pin or a local action.
#
#   bash scripts/ci/tests/check-pinned-actions-test.sh
set -u
ROOT=$(cd "$(dirname "$0")/../../.." && pwd)
FAILS=0
SHA=fbc6f3992d24b796d5a048ff273f7fcc4a7b6c09

run_case() {  # NAME EXPECT(red|green) USES-LINE
  local name=$1 expect=$2 line=$3 dir rc
  dir=$(mktemp -d)
  printf 'jobs:\n  a:\n    steps:\n      - uses: actions/checkout@%s # v5\n%s\n' "$SHA" "$line" > "$dir/w.yml"
  bash "$ROOT/scripts/ci/check-pinned-actions.sh" "$dir" >/dev/null 2>&1; rc=$?
  rm -rf "$dir"
  if { [ "$expect" = red ] && [ $rc -ne 0 ]; } || { [ "$expect" = green ] && [ $rc -eq 0 ]; }; then
    echo "  ok    $name ($expect)"
  else
    echo "  FAIL  $name: expected $expect, check exited $rc"; FAILS=1
  fi
}

run_case "SHA pin"                green "      - uses: denoland/setup-deno@$SHA # v2"
run_case "local action"           green "      - uses: ./.github/actions/x"
run_case "tag ref"                red   "      - uses: denoland/setup-deno@v2"
run_case "uses on its own line"   red   "        uses: actions/upload-artifact@v4"
run_case "quoted tag"             red   "      - uses: 'actions/checkout@v5'"
run_case "short SHA"              red   "      - uses: actions/checkout@fbc6f39"
run_case "branch ref"             red   "      - uses: supabase/setup-cli@main"

bash "$ROOT/scripts/ci/check-pinned-actions.sh" "$(mktemp -d)" >/dev/null 2>&1 \
  && { echo "  FAIL  empty folder: expected red"; FAILS=1; } || echo "  ok    empty folder (red)"

[ $FAILS -eq 0 ] && echo "check-pinned-actions: all cases behave." || exit 1
