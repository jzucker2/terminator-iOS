#!/usr/bin/env bash
# Reports what the project is behind on: Xcode (the project's, this machine's, Apple's newest
# release) and the pinned tools (SwiftLint, XcodeGen, gitleaks), as Markdown. The monthly
# workflow (.github/workflows/stay-current.yml) runs it on CI's runner image, so "this machine"
# is what CI builds with, and files the report as an issue; locally it reports this Mac.
# AGENTS.md ("Staying current with iOS, Xcode and the tools") says what to do about each line.
# The last line is "behind: N", the number of things to act on.
#   scripts/check-current.sh
set -uo pipefail
cd "$(dirname "$0")/.."

behind=0
note() { echo "- $1"; }
act() { echo "- **$1**"; behind=$((behind + 1)); }

newer() { # is version $1 newer than $2? (27.10 > 27.9)
  [[ "$1" != "$2" && "$(printf '%s\n%s\n' "$1" "$2" | sort -V | tail -1)" == "$1" ]]
}

latest_release() { # repo -> latest release tag, without a leading v
  gh api "repos/$1/releases/latest" -q .tag_name 2>/dev/null | sed 's/^v//'
}

echo "## Xcode"
project=$(sed -n 's/^ *xcodeVersion: *"\{0,1\}\([0-9.]*\)"\{0,1\}.*/\1/p' project.yml)
# This machine's newest release Xcode (a beta's build number ends in a letter: 27A5218h).
local_xcode=""
for app in /Applications/Xcode*.app; do
  plist="$app/Contents/version.plist"
  [[ -f "$plist" ]] || continue
  version=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$plist" 2>/dev/null)
  build=$(/usr/libexec/PlistBuddy -c 'Print :ProductBuildVersion' "$plist" 2>/dev/null)
  [[ "$build" =~ [a-z]$ ]] && continue
  if [[ -z "$local_xcode" ]] || newer "$version" "$local_xcode"; then local_xcode=$version; fi
done
# Apple's newest release Xcode, from xcodereleases.com (Apple publishes no feed of its own).
apple=$(curl -fsSL --max-time 30 https://xcodereleases.com/data.json 2>/dev/null | python3 -c '
import json, sys
for x in json.load(sys.stdin):
    if "release" in x.get("version", {}).get("release", {}):
        n = x["version"]["number"]
        print(n if n.count(".") else n + ".0"); break' 2>/dev/null)

note "The project: Xcode $project (\`xcodeVersion\` in \`project.yml\`)."
note "This machine's newest release Xcode: ${local_xcode:-none found}."
if [[ -n "$apple" ]]; then note "Apple's newest release Xcode: $apple."
else note "Apple's newest release Xcode: unknown (xcodereleases.com didn't answer)."; fi
if [[ -n "$apple" && -n "$project" ]] && newer "$apple" "$project"; then
  act "Xcode $apple is out: move the project to it (AGENTS.md's checklist)."
fi
if [[ -n "$local_xcode" && -n "$project" ]] && newer "$project" "$local_xcode"; then
  # On CI's runner this means GitHub hasn't released the project's Xcode yet: allowed for a
  # while, with an open issue saying so (AGENTS.md).
  issue=$(gh issue list --state open --search "Xcode in:title runner in:title" --json number,title \
    -q '.[0] | "#\(.number) (\(.title))"' 2>/dev/null)
  if [[ -n "$issue" ]]; then
    note "This machine is behind the project ($local_xcode, not $project): allowed while $issue is open."
  else
    act "This machine is behind the project ($local_xcode, not $project) and no issue says so: open one (AGENTS.md)."
  fi
elif [[ -n "$local_xcode" && -n "$project" ]] && newer "$local_xcode" "$project"; then
  act "This machine has Xcode $local_xcode, newer than the project's $project: move the project to it."
fi

echo
echo "## Pinned tools"
check_tool() { # name, pinned version, repo
  local latest
  latest=$(latest_release "$3")
  if [[ -z "$latest" ]]; then
    note "$1 $2: couldn't check $3's releases."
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
