#!/usr/bin/env bash
# Every third-party action in .github/workflows is pinned to a full commit SHA,
# so a moved tag can't change what CI runs. Local actions (./...) are exempt.
# Keep the tag as a comment: `uses: actions/checkout@<40-hex sha> # v5`.
#
#   bash scripts/ci/check-pinned-actions.sh [workflow dir]
set -u
dir=${1:-.github/workflows}
found=0; for f in "$dir"/*.yml "$dir"/*.yaml; do [ -e "$f" ] && found=1; done
[ $found = 1 ] || { echo "No workflow files in $dir."; exit 1; }
bad=$(grep -nE '^[[:space:]]*(-[[:space:]]+)?uses:[[:space:]]' "$dir"/*.yml "$dir"/*.yaml 2>/dev/null \
  | grep -vE 'uses:[[:space:]]+["'"'"']?\./' \
  | grep -vE 'uses:[[:space:]]+["'"'"']?[^@[:space:]]+@[0-9a-f]{40}(["'"'"'])?([[:space:]]|$)')
if [ -n "$bad" ]; then
  echo "Actions not pinned to a commit SHA:"; echo "$bad"; exit 1
fi
echo "All actions pinned."
