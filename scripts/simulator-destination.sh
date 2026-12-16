#!/usr/bin/env bash
# Prints an xcodebuild destination for an available iPhone simulator on the newest iOS runtime
# installed: SIMULATOR_NAME if set and found (e.g. "iPhone 17 Pro"), otherwise the first iPhone.
# The newest, because a machine can have several runtimes, and an older one can be broken with
# the current Xcode: on CI's runner the iOS 27.0 simulator's keyboard (InputUI) crashed at every
# launch under Xcode 27.2, hanging any test that typed (docs/testing.md, "Known flakes"); simctl
# lists runtimes oldest first, so taking the first iPhone listed picked it.
set -euo pipefail

udid=$(xcrun simctl list --json devices available | SIMULATOR_NAME="${SIMULATOR_NAME:-}" CI="${CI:-}" python3 -c '
import json, os, re, sys

def version(runtime):  # com.apple.CoreSimulator.SimRuntime.iOS-27-2 -> (27, 2)
    m = re.search(r"\.iOS-(\d+)-(\d+)", runtime)
    return (int(m.group(1)), int(m.group(2))) if m else None

wanted = os.environ["SIMULATOR_NAME"]
runtimes = sorted(((version(r), d) for r, d in json.load(sys.stdin)["devices"].items() if version(r)),
                  key=lambda rd: rd[0], reverse=True)
for want in ([wanted] if wanted else []) + [None]:
    for v, devices in runtimes:
        for device in devices:
            if device["name"].startswith("iPhone") and (want is None or device["name"] == want):
                print(device["udid"])
                # On CI, logged, so a run says what it tested on (stderr: stdout is the destination).
                if os.environ.get("CI"):
                    print("Simulator: %s, iOS %d.%d (%s)" % (device["name"], v[0], v[1], device["udid"]), file=sys.stderr)
                sys.exit()
')
if [[ -z "$udid" ]]; then
  echo "No available iPhone simulator. Install one in Xcode › Settings › Components." >&2
  exit 1
fi
echo "platform=iOS Simulator,id=$udid"
