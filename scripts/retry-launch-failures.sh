#!/usr/bin/env bash
# Runs the tests, and if they fail only because the simulator didn't launch the app, runs the
# failed tests once more. A known iOS simulator problem on CI's small runners, not the tests'
# (AGENTS.md, "UI tests must not be flaky"; docs/testing.md, "Known flakes"). Any other failure
# fails at once, with no retry. A second run of just the failed tests, rather than xcodebuild's
# -retry-tests-on-failure, because a launch failure restarts the test runner and xcodebuild then
# skips the retry.
#   scripts/retry-launch-failures.sh <result bundle> <xcodebuild command...>
# The command must not name a result bundle; its -only-testing and -skip-testing are replaced
# by the failed tests for the retry, whose results go next to the first run's (…-retry.xcresult).
set -uo pipefail
bundle=${1:?usage: scripts/retry-launch-failures.sh <result bundle> <xcodebuild command...>}
shift
[[ "$bundle" == *.xcresult ]] || { echo "The result bundle must end in .xcresult" >&2; exit 2; }

"$@" -resultBundlePath "$bundle" && exit 0
status=$?

# One line per failed test: "launch <id>" when every failure was the app not launching, or
# "other <id> <first message>".
failures=$(xcrun xcresulttool get test-results tests --path "$bundle" 2>/dev/null | python3 -c '
import json, sys

# The only failures retried: XCTest failing to launch the app. Matched as XCTest words them;
# add one only with the evidence in docs/testing.md.
LAUNCH_FAILURES = (
    "does not have a process ID",
    "Timed out while launching application",
    # Killing the app left by the test before, at launch: it died, but XCTest never saw it (0.22.0).
    "Failed to terminate com.jzucker2.terminator",
)

def walk(node, bundle=None):
    if node.get("nodeType", "").endswith("test bundle"):  # "Unit test bundle", "UI test bundle"
        bundle = node.get("name")
    if node.get("nodeType") == "Test Case":
        if node.get("result") == "Failed":
            messages = [m["name"] for m in node.get("children", []) if m.get("nodeType") == "Failure Message"]
            test = bundle + "/" + node.get("nodeIdentifier", node.get("name", "")).removesuffix("()")
            if messages and all(any(f in m for f in LAUNCH_FAILURES) for m in messages):
                print("launch", test)
            else:
                print("other", test, (messages or ["(no message)"])[0].replace("\n", " "))
        return
    for child in node.get("children", []):
        walk(child, bundle)

for root in json.load(sys.stdin)["testNodes"]:
    walk(root)
')

if [[ $? -ne 0 ]]; then
  echo "Couldn't read the failed tests from $bundle, so nothing is retried." >&2
  exit "$status"
fi
if [[ -z "$failures" ]]; then
  echo "The tests failed (exit $status) with no failed test to retry." >&2
  exit "$status"
fi
if grep -q '^other ' <<< "$failures"; then
  echo "Not retried: a test failed for something other than the app not launching." >&2
  exit "$status"
fi

args=()
for arg in "$@"; do
  case "$arg" in
    -only-testing:*|-skip-testing:*) ;;
    *) args+=("$arg") ;;
  esac
done
while read -r _ test; do
  echo "::warning::$test: the app didn't launch, so it runs once more (scripts/retry-launch-failures.sh)"
  args+=("-only-testing:$test")
done <<< "$failures"

retry=${bundle%.xcresult}-retry.xcresult
rm -rf "$retry"
"${args[@]}" -resultBundlePath "$retry"
