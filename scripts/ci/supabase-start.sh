#!/usr/bin/env bash
# CI's `supabase start`, with retries (pattern from FXE's ci-supabase-start.sh).
#
#   bash scripts/ci/supabase-start.sh -x realtime,storage-api,...
#
# On GitHub's runners the first start sometimes dies half way: the registry
# answers "rate exceeded" to an image pull, or a half-started attempt holds
# the database port. A failed start is stopped and tried again, up to three
# times, waiting longer each time.
set -u
for attempt in 1 2 3; do
  if supabase start "$@"; then exit 0; fi
  echo "::warning::supabase start failed (attempt $attempt of 3); stopping and trying again."
  supabase stop --no-backup >/dev/null 2>&1 || true
  docker ps -aq --filter "label=com.supabase.cli.project" | xargs -r docker rm -f >/dev/null 2>&1 || true
  [ "$attempt" -lt 3 ] && sleep $((attempt * 30))
done
echo "::error::supabase start failed three times."
exit 1
