#!/usr/bin/env bash
# Boots the simulator and launches the built app on it until a launch is quick, before the UI
# tests start (make test-shard runs it between building and testing). On a fresh CI runner (3
# CPUs) the simulator's own services are still busy after booting, so the first launch can take
# minutes, past XCTest's launch timeout, failing whichever test launches first; launched here,
# nothing times out, and the tests launch into a simulator that has settled. docs/testing.md,
# "Known flakes", has the evidence.
#   scripts/warm-up-simulator.sh <destination> <path to Terminator.app>
set -euo pipefail

destination=$1
app=$2
quick=15     # seconds: a launch this fast means the simulator has settled
attempts=6   # launches at most, before going on anyway (the tests then show what's wrong)

# The simulator: the destination's id, or the available iPhone with its name.
udid=$(tr ',' '\n' <<< "$destination" | sed -n 's/^id=//p')
if [[ -z "$udid" ]]; then
  name=$(tr ',' '\n' <<< "$destination" | sed -n 's/^name=//p')
  udid=$(xcrun simctl list devices available | { grep -F "    $name (" || true; } | head -1 |
    sed -E 's/.*\(([0-9A-F-]{36})\).*/\1/')
fi
[[ -n "$udid" ]] || { echo "warm-up: no simulator for $destination" >&2; exit 1; }
bundle_id=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$app/Info.plist")

started=$(date +%s)
xcrun simctl bootstatus "$udid" -b > /dev/null
echo "warm-up: booted in $(( $(date +%s) - started ))s"
xcrun simctl install "$udid" "$app"

for (( i = 1; i <= attempts; i++ )); do
  t=$(date +%s)
  # -ui-testing: the app talks to its built-in fake server, never the network.
  xcrun simctl launch --terminate-running-process "$udid" "$bundle_id" -ui-testing > /dev/null
  took=$(( $(date +%s) - t ))
  xcrun simctl terminate "$udid" "$bundle_id" 2> /dev/null || true
  echo "warm-up: launch $i took ${took}s"
  if (( took < quick )); then
    echo "warm-up: settled after $(( $(date +%s) - started ))s"
    exit 0
  fi
done
echo "warm-up: still slow after $attempts launches ($(( $(date +%s) - started ))s); testing anyway"
