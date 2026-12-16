#!/usr/bin/env bash
# Reports what the project is behind on: Xcode (the project's, this machine's, Apple's newest
# release) and the pinned tools (SwiftLint, XcodeGen, gitleaks), as Markdown. The monthly
# workflow (.github/workflows/stay-current.yml) runs it on CI's runner image, so "this machine"
# is what CI builds with, and files the report as an issue; locally it reports this Mac.
# AGENTS.md ("Staying current with iOS, Xcode and the tools") says what to do about each line.
# The last two lines are "behind: N" (things to act on) and "incomplete: N" (lookups that
# failed, so the report can't say nothing is behind).
#   scripts/check-current.sh
set -uo pipefail
cd "$(dirname "$0")/.."

behind=0
incomplete=0
note() { echo "- $1"; }
act() { echo "- **$1**"; behind=$((behind + 1)); }
unknown() { echo "- $1 (couldn't check)"; incomplete=$((incomplete + 1)); }

newer() { # is version $1 newer than $2? (27.10 > 27.9)
  [[ "$1" != "$2" && "$(printf '%s\n%s\n' "$1" "$2" | sort -V | tail -1)" == "$1" ]]
}

latest_release() { # repo -> latest release tag, without a leading v
  gh api "repos/$1/releases/latest" -q .tag_name 2>/dev/null | sed 's/^v//'
}

# Apple publishes no feed of Xcode releases; xcodereleases.com lists each build and whether it
# was a release, a beta or a release candidate.
releases=$(curl -fsSL --max-time 30 https://xcodereleases.com/data.json 2>/dev/null)
release_info() { # "newest" -> Apple's newest release version; a build number -> release|other|unknown
  python3 -c '
import json, sys
try:
    data = json.loads(sys.stdin.read())
except ValueError:
    sys.exit()
want = sys.argv[1]
def number(x):
    n = x["version"]["number"]
    return n if "." in n else n + ".0"
if want == "newest":
    print(next((number(x) for x in data if "release" in x["version"].get("release", {})), ""))
else:
    kinds = [x["version"].get("release", {}) for x in data if x["version"].get("build") == want]
    print("release" if any("release" in k for k in kinds) else ("other" if kinds else "unknown"))
' "$1" <<< "$releases"
}

echo "## Xcode"
project=$(sed -n 's/^ *xcodeVersion: *"\{0,1\}\([0-9.]*\)"\{0,1\}.*/\1/p' project.yml)
note "The project: Xcode $project (\`xcodeVersion\` in \`project.yml\`)."

# This machine's newest release Xcode. A build's number doesn't say whether it's a beta (Xcode
# 15.0's release was 15A240d), so ask xcodereleases.com; for a build it doesn't know, go by the
# app's name (Xcode-beta.app from Apple, Xcode_27.3_beta.app on GitHub's runners).
local_xcode=""
for link in /Applications/Xcode*.app; do
  # Judged by the app itself: on GitHub's runners Xcode.app and Xcode_27.3.app can be links to
  # a beta's Xcode_27.3_beta.app.
  app=$(cd -P "$link" 2>/dev/null && pwd) || continue
  plist="$app/Contents/version.plist"
  [[ -f "$plist" ]] || continue
  version=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$plist" 2>/dev/null)
  build=$(/usr/libexec/PlistBuddy -c 'Print :ProductBuildVersion' "$plist" 2>/dev/null)
  kind=unknown
  [[ -n "$releases" ]] && kind=$(release_info "$build")
  [[ -n "$kind" ]] || kind=unknown # the feed wasn't usable JSON
  if [[ "$kind" == other ]] || { [[ "$kind" == unknown ]] && [[ "${app##*/}" =~ [Bb]eta|RC|[Cc]andidate ]]; }; then
    continue
  fi
  if [[ -z "$local_xcode" ]] || newer "$version" "$local_xcode"; then local_xcode=$version; fi
done
if [[ -n "$local_xcode" ]]; then
  note "This machine's newest release Xcode: $local_xcode."
else
  unknown "This machine's newest release Xcode: none found"
fi

apple=""
[[ -n "$releases" ]] && apple=$(release_info newest)
if [[ -n "$apple" ]]; then
  note "Apple's newest release Xcode: $apple."
  if [[ -n "$project" ]] && newer "$apple" "$project"; then
    act "Xcode $apple is out: move the project to it (AGENTS.md's checklist)."
  fi
else
  unknown "Apple's newest release Xcode: xcodereleases.com didn't answer"
fi

# On CI's runner, an open issue saying CI's Xcode is behind the project's (#18 was the first):
# it allows the lag, and once the runner has caught up it's to be closed (AGENTS.md).
lag_issue=""
lag_lookup=ok
if [[ -n "${GITHUB_ACTIONS:-}" ]]; then
  lag_issue=$(gh issue list --state open --search "Xcode in:title runner in:title" --json number,title \
    -q '.[0] // empty | "#\(.number) (\(.title))"' 2>/dev/null) || lag_lookup=failed
fi

if [[ -n "$local_xcode" && -n "$project" ]] && newer "$project" "$local_xcode"; then
  if [[ -z "${GITHUB_ACTIONS:-}" ]]; then
    act "This Mac is behind the project ($local_xcode, not $project): install Xcode $project."
  elif [[ "$lag_lookup" == failed ]]; then
    unknown "CI's runner is behind the project ($local_xcode, not $project): whether an issue says so"
  elif [[ -n "$lag_issue" ]]; then
    # CI's runner image doesn't have the project's Xcode yet: allowed for a while.
    note "CI's runner is behind the project ($local_xcode, not $project): allowed while $lag_issue is open."
  else
    act "CI's runner is behind the project ($local_xcode, not $project) and no issue says so: open one (AGENTS.md)."
  fi
else
  if [[ -n "$local_xcode" && -n "$project" ]] && newer "$local_xcode" "$project"; then
    act "This machine has Xcode $local_xcode, newer than the project's $project: move the project to it."
  fi
  if [[ -n "$local_xcode" && -n "$project" && -n "${GITHUB_ACTIONS:-}" ]]; then
    if [[ "$lag_lookup" == failed ]]; then
      unknown "CI's runner has caught up with the project: whether an issue still says it's behind"
    elif [[ -n "$lag_issue" ]]; then
      act "CI's runner has Xcode $local_xcode now, so $lag_issue is done: move CI to it and close the issue (AGENTS.md)."
    fi
  fi
fi

echo
echo "## Pinned tools"
check_tool() { # name, pinned version, repo
  local latest
  latest=$(latest_release "$3")
  if [[ -z "$latest" ]]; then
    unknown "$1 $2: $3's releases didn't answer"
  elif newer "$latest" "$2"; then
    act "$1 $latest is out (pinned: $2). Update it as AGENTS.md says."
  else
    note "$1 $2: current."
  fi
}
check_tool SwiftLint "$(sed -n 's/^SWIFTLINT_VERSION=//p' scripts/install-tools.sh)" realm/SwiftLint
check_tool XcodeGen "$(sed -n 's/^XCODEGEN_VERSION=//p' scripts/install-tools.sh)" yonaskolb/XcodeGen
check_tool gitleaks "$(sed -n 's/^GITLEAKS_IMAGE ?= .*:v//p' Makefile)" gitleaks/gitleaks
note "The workflows' actions: Dependabot's monthly pull request."

echo
echo "behind: $behind"
echo "incomplete: $incomplete"
