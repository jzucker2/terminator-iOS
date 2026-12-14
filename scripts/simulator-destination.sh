#!/usr/bin/env bash
# Prints an xcodebuild destination for an available iPhone simulator: SIMULATOR_NAME if set
# and found (e.g. "iPhone 17 Pro"), otherwise the first available iPhone.
set -euo pipefail

devices=$(xcrun simctl list devices available)
udid=""
if [[ -n "${SIMULATOR_NAME:-}" ]]; then
  udid=$(grep -F "    ${SIMULATOR_NAME} (" <<<"$devices" | head -1 | grep -oE '[0-9A-F]{8}-([0-9A-F]{4}-){3}[0-9A-F]{12}' || true)
fi
if [[ -z "$udid" ]]; then
  udid=$(grep -E '^ +iPhone' <<<"$devices" | head -1 | grep -oE '[0-9A-F]{8}-([0-9A-F]{4}-){3}[0-9A-F]{12}' || true)
fi
if [[ -z "$udid" ]]; then
  echo "No available iPhone simulator. Install one in Xcode › Settings › Components." >&2
  exit 1
fi
echo "platform=iOS Simulator,id=$udid"
