#!/usr/bin/env bash
# After a test run with one retry (-retry-tests-on-failure -test-iterations 2), fails unless
# every test that needed its retry first failed only because the simulator didn't launch the
# app: a known iOS simulator problem on CI's runners, not the test's (AGENTS.md, "UI tests must
# not be flaky"; docs/testing.md, "Known flakes"). Any other first failure is a flaky test, and
# fails the run even though the retry passed. Prints each retry, forgiven or not.
#   scripts/check-retries.sh <result bundle>
set -euo pipefail
bundle=${1:?usage: scripts/check-retries.sh <result bundle>}

xcrun xcresulttool get test-results tests --path "$bundle" | python3 -c '
import json, sys

# The only first failures a retry may forgive: XCTest failing to launch the app. Matched
# exactly as XCTest words them; add one only with the evidence in docs/testing.md.
LAUNCH_FAILURES = (
    "does not have a process ID",
    "Timed out while launching application",
)

def cases(node):
    if node.get("nodeType") == "Test Case":
        yield node
    for child in node.get("children", []):
        yield from cases(child)

forgiven, flaky = [], []
for root in json.load(sys.stdin)["testNodes"]:
    for case in cases(root):
        runs = [c for c in case.get("children", []) if c.get("nodeType") == "Repetition"]
        failed = [r for r in runs if r.get("result") == "Failed"]
        if not failed or case.get("result") != "Passed":
            continue  # never retried, or failed for good (the run already fails)
        messages = [m["name"] for r in failed for m in r.get("children", [])
                    if m.get("nodeType") == "Failure Message"]
        name = case.get("nodeIdentifier") or case.get("name")
        if messages and all(any(f in m for f in LAUNCH_FAILURES) for m in messages):
            forgiven.append((name, messages))
        else:
            flaky.append((name, messages or ["(no message)"]))

for name, messages in forgiven:
    print(f"::warning::{name} passed on its retry after the app failed to launch: {messages[0]}")
for name, messages in flaky:
    print(f"::error::{name} is flaky: it failed, then passed on its retry: {messages[0]}")
if flaky:
    sys.exit(1)
'
