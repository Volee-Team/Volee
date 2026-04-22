#!/usr/bin/env bash
# run-two-sims.sh — launch Volee on two simulators side-by-side so you can
# play both sides of a challenge from the same Mac.
#
# Usage:
#   ./scripts/run-two-sims.sh                       # default pair
#   ./scripts/run-two-sims.sh "iPhone 17" "iPhone 17 Pro"
#
# Tip: if the second window doesn't appear, use Simulator's
# "Window > <device name>" menu — both devices ARE booted, the OS
# just sometimes doesn't auto-foreground the second window.

set -euo pipefail

SIM_A="${1:-iPhone 17}"
SIM_B="${2:-iPhone 17 Pro}"

cd "$(dirname "$0")/.."

# --- Bundle id (from Local.xcconfig, falls back so John can run too) ---
BUNDLE_ID=$(grep -E '^[[:space:]]*PRODUCT_BUNDLE_IDENTIFIER' Local.xcconfig 2>/dev/null \
  | head -1 | sed -E 's/.*=[[:space:]]*//' | tr -d '"' || true)
if [ -z "$BUNDLE_ID" ]; then
  echo "❌ No PRODUCT_BUNDLE_IDENTIFIER in Local.xcconfig. Create it first."
  exit 1
fi
echo "→ Bundle id: $BUNDLE_ID"

# --- Pre-flight: verify both device names exist ---
for SIM in "$SIM_A" "$SIM_B"; do
  if ! xcrun simctl list devices available | grep -qE "^[[:space:]]*${SIM} \("; then
    echo "❌ Simulator named '$SIM' not found. Available iPhones:"
    xcrun simctl list devices available | grep -iE 'iphone' | sed 's/^/    /'
    exit 1
  fi
done

if [ "$SIM_A" = "$SIM_B" ]; then
  echo "❌ Both sims are '$SIM_A' — pick two different devices."
  exit 1
fi

# --- Quit Simulator first so it cleanly picks up both new boots ---
echo "→ Quitting any running Simulator instance"
osascript -e 'tell application "Simulator" to quit' >/dev/null 2>&1 || true
sleep 1

# --- Boot both, then BLOCK until each is fully ready ---
for SIM in "$SIM_A" "$SIM_B"; do
  echo "→ Booting $SIM"
  # `boot` succeeds-but-warns if already booted; only fail on real errors.
  xcrun simctl boot "$SIM" 2>&1 | grep -v 'state: Booted' || true
done
for SIM in "$SIM_A" "$SIM_B"; do
  echo "→ Waiting for $SIM to finish booting"
  xcrun simctl bootstatus "$SIM" -b
done

# --- Open Simulator.app — should now show one window per booted device ---
echo "→ Opening Simulator.app"
open -a Simulator

# --- Build once for the simulator slice ---
DERIVED=/tmp/volee-twosim
rm -rf "$DERIVED"
echo "→ Building Volee (debug, sim slice) to $DERIVED — this takes a minute"
xcodebuild \
  -scheme Volee \
  -destination "platform=iOS Simulator,name=$SIM_A" \
  -derivedDataPath "$DERIVED" \
  -configuration Debug \
  -quiet \
  build

APP_PATH=$(/usr/bin/find "$DERIVED/Build/Products" -name 'Volee.app' -type d | head -1)
if [ -z "$APP_PATH" ]; then
  echo "❌ Couldn't find built Volee.app — build may have failed silently."
  echo "   Re-run without -quiet:  xcodebuild -scheme Volee -destination 'platform=iOS Simulator,name=$SIM_A' -derivedDataPath $DERIVED build"
  exit 1
fi
echo "→ Built: $APP_PATH"

# --- Install + launch on each ---
for SIM in "$SIM_A" "$SIM_B"; do
  echo "→ Installing on $SIM"
  xcrun simctl install "$SIM" "$APP_PATH"
  echo "→ Launching $BUNDLE_ID on $SIM"
  xcrun simctl launch "$SIM" "$BUNDLE_ID" >/dev/null
done

# --- Tile the windows: SIM_A on the left, SIM_B on the right ---
sleep 1
osascript <<'EOF' || true
tell application "System Events" to tell process "Simulator"
  set winList to every window
  if (count of winList) ≥ 2 then
    set position of window 1 to {0, 25}
    set position of window 2 to {720, 25}
  end if
end tell
EOF

# --- Final sanity report ---
echo ""
echo "✅ Done. Currently booted simulators:"
xcrun simctl list devices booted | grep -iE 'iphone' | sed 's/^/    /'
echo ""
echo "If you only see one window, look in Simulator → Window menu — both"
echo "devices ARE running, the OS just hides the second window sometimes."
