#!/usr/bin/env bash
# Shows the edge function tests can fail: each mutation copies
# supabase/functions to a temp dir, breaks one rule there, and expects the
# named test file to go red. A mutation that stays green fails this script.
set -uo pipefail
cd "$(dirname "$0")/../.."
fails=0

mutate() { # NAME FILE FROM TO TEST
  local name="$1" file="$2" from="$3" to="$4" test="$5" dir
  dir="$(mktemp -d)"
  cp -R supabase/functions/. "$dir/"
  if ! FROM="$from" TO="$to" python3 - "$dir/$file" <<'PY'
import os, sys
p = sys.argv[1]; s = open(p).read(); f = os.environ["FROM"]
if s.count(f) != 1: sys.exit(f"mutation text found {s.count(f)} times in {p}")
open(p, "w").write(s.replace(f, os.environ["TO"]))
PY
  then echo "  FAIL  $name: could not apply"; fails=$((fails + 1)); rm -rf "$dir"; return; fi
  local out
  if out=$(FUNCTIONS_DIR="$dir" bash tests/functions/run.sh "tests/functions/$test" 2>&1); then
    echo "  FAIL  $name: $test stayed green"; fails=$((fails + 1))
  elif ! grep -q "FAILED" <<<"$out" || grep -q "Type checking failed\|Module not found" <<<"$out"; then
    # Red, but because the copy didn't load: proves nothing about the rule.
    echo "  FAIL  $name: the mutated copy didn't load"; fails=$((fails + 1))
  else
    echo "  ok    $name"
  fi
  rm -rf "$dir"
}

mutate "sign-in hands back the email" sign-in/index.ts \
  'return Response.json({ access_token: s.access_token, refresh_token: s.refresh_token });' \
  'return Response.json({ access_token: s.access_token, refresh_token: s.refresh_token, email });' \
  sign_in_test.ts
mutate "password reset tells unknown usernames apart" password-reset/index.ts \
  'if (email) {' 'if (true) {' \
  password_reset_test.ts
mutate "send-push lets a player send any title" send-push/index.ts \
  '!ALLOWED_TITLES.has(String(title)) || ' '' send_push_test.ts
mutate "send-push skips the shared-challenge check" send-push/index.ts \
  'if (relErr || !shared || shared.length === 0) {' 'if (relErr) {' send_push_test.ts
mutate "family_switch skips the same-family check" family_switch/index.ts \
  'if (callerMemberErr || !callerMember) {' 'if (callerMemberErr) {' family_switch_test.ts
mutate "delete_account deletes any kid-role login" delete_account/index.ts \
  'if (!dep?.user?.email?.toLowerCase().endsWith("@kid.volee.local")) continue;' '' delete_account_test.ts
mutate "family_transfer lets anyone start" family_transfer/index.ts \
  'if (!family || family.owner_id !== callerId) return' 'if (!family) return' family_transfer_test.ts
mutate "create_family_kid lets anyone add kids" create_family_kid/index.ts \
  'if (family.owner_id !== callerId) {' 'if (false) {' create_family_kid_test.ts
mutate "storekit_history skips the admin check" storekit_history/index.ts \
  'if (isAdmin !== true) return' 'if (isAdmin === "never") return' storekit_history_test.ts
mutate "Apple JWS accepts a leaf without the App Store marker" storekit_notifications/apple_jws.ts \
  'if (!leaf.extOids.includes(OID_APPLE_RECEIPT_SIGNING_LEAF)) throw' 'if (false) throw' storekit_notifications_test.ts
mutate "Apple JWS skips the signature" storekit_notifications/apple_jws.ts \
  'if (!ok) throw new Error("JWS signature invalid");' '' storekit_notifications_test.ts
mutate "Apple JWS accepts any intermediate under a trusted root" storekit_notifications/apple_jws.ts \
  'if (!(await verifyCertSignedBy(inter, root))) throw' 'if (false) throw' storekit_notifications_test.ts
mutate "Apple JWS accepts a leaf the intermediate didn't sign" storekit_notifications/apple_jws.ts \
  'if (!(await verifyCertSignedBy(leaf, inter))) throw' 'if (false) throw' storekit_notifications_test.ts
mutate "Apple JWS ignores certificate dates" storekit_notifications/apple_jws.ts \
  'if (now < c.notBefore || now > c.notAfter) throw' 'if (false) throw' storekit_notifications_test.ts
mutate "Apple JWS accepts an intermediate without the WWDR marker" storekit_notifications/apple_jws.ts \
  'if (!inter.extOids.includes(OID_APPLE_WWDR_INTERMEDIATE)) throw' 'if (false) throw' storekit_notifications_test.ts
mutate "send-push counts a pending or declined challenge" send-push/index.ts \
  '.in("status", ["accepted", "scheduled", "score_pending", "completed"])' '' send_push_test.ts
mutate "delete_account looks up any family" delete_account/index.ts \
  '.eq("owner_id", userId)' '' delete_account_test.ts
mutate "delete_account deletes non-kid synthetic logins" delete_account/index.ts \
  'if (m.role !== "kid") continue;' '' delete_account_test.ts
mutate "storekit_notifications expires on a declined refund" storekit_notifications/index.ts \
  '    case "REFUND":
      return "expired";' '    case "REFUND":
    case "REFUND_DECLINED":
      return "expired";' storekit_notifications_test.ts
mutate "renewal-status changes re-open subscriptions" storekit_notifications/index.ts \
  '    case "DID_CHANGE_RENEWAL_STATUS":
      return null;' '    case "DID_CHANGE_RENEWAL_STATUS":
      return "active";' storekit_notifications_test.ts
mutate "a reversed refund re-opens a lapsed subscription" storekit_notifications/index.ts \
  'if (newStatus !== null && !lapsed) {' 'if (newStatus !== null) {' storekit_notifications_test.ts
mutate "kid username check treats _ as a wildcard" create_family_kid/index.ts \
  '.eq("username", username)' '.ilike("username", username)' create_family_kid_test.ts
mutate "storekit_notifications trusts any bundle" storekit_notifications/index.ts \
  'if (notification.data?.bundleId !== BUNDLE_ID) throw' 'if (false) throw' storekit_notifications_test.ts

[ "$fails" -eq 0 ] && echo "every mutation went red" || { echo "$fails mutation(s) stayed green"; exit 1; }
