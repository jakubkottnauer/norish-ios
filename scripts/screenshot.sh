#!/usr/bin/env bash
# Builds the app, runs it in a simulator signed in to the dev server, and saves a screenshot.
#   scripts/screenshot.sh <out.png> [tab] [recipe name] [cook]
#   e.g. scripts/screenshot.sh /tmp/plan.png plan
set -euo pipefail
cd "$(dirname "$0")/.."
OUT="$1"; TAB="${2:-recipes}"; RECIPE="${3:-}"; COOK="${4:-}"
DEVICE="${DEVICE:-iPhone 18 Pro}"
EMAIL=$(sed -n 's/^TEST_EMAIL="\(.*\)"/\1/p' scripts/dev-server.sh)
PASSWORD=$(sed -n 's/^TEST_PASSWORD="\(.*\)"/\1/p' scripts/dev-server.sh)

if [ -z "${SKIP_BUILD:-}" ]; then
  xcodebuild -project NorishIOS.xcodeproj -scheme Norish -configuration Debug \
    -destination "platform=iOS Simulator,name=$DEVICE" -derivedDataPath build/dd build -quiet
fi
xcrun simctl boot "$DEVICE" 2>/dev/null || true
xcrun simctl bootstatus "$DEVICE" -b >/dev/null
xcrun simctl uninstall "$DEVICE" dev.norish.ios 2>/dev/null || true  # signed out, so the dev account signs in
xcrun simctl install "$DEVICE" build/dd/Build/Products/Debug-iphonesimulator/Norish.app
xcrun simctl terminate "$DEVICE" dev.norish.ios 2>/dev/null || true
SIMCTL_CHILD_NORISH_DEV_SERVER=http://localhost:3000 \
SIMCTL_CHILD_NORISH_DEV_EMAIL="$EMAIL" SIMCTL_CHILD_NORISH_DEV_PASSWORD="$PASSWORD" \
SIMCTL_CHILD_NORISH_DEV_TAB="$TAB" SIMCTL_CHILD_NORISH_DEV_RECIPE="$RECIPE" SIMCTL_CHILD_NORISH_DEV_COOK="$COOK" \
  xcrun simctl launch "$DEVICE" dev.norish.ios >/dev/null
sleep "${WAIT:-5}"
xcrun simctl io "$DEVICE" screenshot "$OUT" >/dev/null
echo "$OUT"
