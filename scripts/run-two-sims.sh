#!/usr/bin/env bash
# run-two-sims.sh — launch Volee on two simulators side-by-side so you can
# play both sides of a challenge from the same Mac.
#
# Usage:
#   ./scripts/run-two-sims.sh           # default pair (iPhone 17 + iPhone 17 Pro)
#   ./scripts/run-two-sims.sh "iPhone 17" "iPhone 16e"
#
# What it does:
#   1. Boots both named simulators.
#   2. Builds Volee once (debug, simulator slice).
#   3. Installs the .app on each.
#   4. Launches Volee on each.
#   5. Tiles them on screen (left/right halves) so you can see both at once.

set -euo pipefail

SIM_A="${1:-iPhone 17}"
SIM_B="${2:-iPhone 17 Pro}"

cd "$(dirname "$0")/.."

# Read bundle ID from Local.xcconfig — keeps the script in sync with whoever
# is running it (don't hardcode com.Alex-Epstein.volee).
BUNDLE_ID=$(grep -E '^PRODUCT_BUNDLE_IDENTIFIER' Local.xcconfig 2>/dev/null \
  | head -1 | sed -E 's/.*=[[:space:]]*//' || true)
if [ -z "$BUNDLE_ID" ]; then
  BUNDLE_ID="com.Alex-Epstein.volee"
  echo "⚠️  No Local.xcconfig bundle id found — falling back to $BUNDLE_ID"
fi
echo "Bundle ID: $BUNDLE_ID"

echo "→ Booting $SIM_A and $SIM_B (no-op if already booted)"
xcrun simctl boot "$SIM_A" 2>/dev/null || true
xcrun simctl boot "$SIM_B" 2>/dev/null || true
open -a Simulator

echo "→ Building Volee for simulator (debug)"
DERIVED=/tmp/volee-twosim
rm -rf "$DERIVED"
xcodebuild \
  -scheme Volee \
  -destination "platform=iOS Simulator,name=$SIM_A" \
  -derivedDataPath "$DERIVED" \
  -configuration Debug \
  -quiet \
  build

APP_PATH=$(/usr/bin/find "$DERIVED/Build/Products" -name 'Volee.app' -type d | head -1)
if [ -z "$APP_PATH" ]; then
  echo "❌ Couldn't find built Volee.app — build may have failed."
  exit 1
fi
echo "App: $APP_PATH"

for SIM in "$SIM_A" "$SIM_B"; do
  echo "→ Installing on $SIM"
  xcrun simctl install "$SIM" "$APP_PATH"
  echo "→ Launching on $SIM"
  xcrun simctl launch "$SIM" "$BUNDLE_ID" >/dev/null
done

# Tile windows: left half = SIM_A, right half = SIM_B.
# AppleScript talks to Simulator.app's window manager.
sleep 1
osascript <<EOF || true
tell application "Simulator"
  activate
  set screenBounds to bounds of window of desktop
end tell
tell application "System Events" to tell process "Simulator"
  set winList to windows
  if (count of winList) ≥ 2 then
    set position of window 1 to {0, 25}
    set position of window 2 to {720, 25}
  end if
end tell
EOF

echo "✅ Both sims running. Sign in as a different account on each."
