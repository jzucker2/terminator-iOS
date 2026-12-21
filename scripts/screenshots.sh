#!/usr/bin/env bash
# Takes the docs' screenshots into docs/images (make screenshots): ScreenshotUITests on the
# simulator, against the app's built-in fake server, so they show only its made-up data. The
# status bar is set to a tidy one first, and the images are scaled down for the web.
set -euo pipefail
cd "$(dirname "$0")/.."
destination=$(scripts/simulator-destination.sh)
udid=${destination##*id=}
out="$PWD/docs/images"
mkdir -p "$out"

xcrun simctl boot "$udid" 2>/dev/null || true
xcrun simctl bootstatus "$udid" -b > /dev/null
xcrun simctl ui "$udid" appearance light
xcrun simctl status_bar "$udid" override --time 9:41 --dataNetwork wifi --wifiMode active --wifiBars 3 \
  --cellularMode active --cellularBars 4 --batteryState charged --batteryLevel 100
trap 'xcrun simctl status_bar "$udid" clear' EXIT

TEST_RUNNER_SCREENSHOTS_DIR="$out" xcodebuild -project Terminator.xcodeproj -scheme Terminator \
  -destination "$destination" -derivedDataPath build/DerivedData \
  test -only-testing:TerminatorUITests/ScreenshotUITests -quiet

for image in "$out"/*.png; do
  sips --resampleWidth 600 "$image" > /dev/null
done
ls -l "$out"
