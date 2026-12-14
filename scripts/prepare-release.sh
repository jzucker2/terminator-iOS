#!/usr/bin/env bash
# Check the app's version and write the release notes for it.
#
# The version is MARKETING_VERSION in Config/Base.xcconfig, and the build number is
# CURRENT_PROJECT_VERSION. Run from the repo root with full history and tags.
#
#   scripts/prepare-release.sh          for the Release workflow: writes version, build, tag,
#                                       tag_exists and previous to $GITHUB_OUTPUT, and the
#                                       notes to release-notes.md
#   scripts/prepare-release.sh --check  for a pull request: also fails if the version is
#                                       already released, since merging it must release it
#
# Fails if the version isn't MAJOR.MINOR.PATCH, or it or the build number isn't above the
# latest release's. Locally: scripts/prepare-release.sh --check
set -euo pipefail

check=false
[[ "${1:-}" == "--check" ]] && check=true

config="Config/Base.xcconfig"
out="${GITHUB_OUTPUT:-/dev/stdout}"
repo="${GITHUB_REPOSITORY:-$(git remote get-url origin | sed -E 's#.*github.com[:/](.*)\.git$#\1#')}"

setting() {  # setting NAME < xcconfig: that setting's value
  sed -n "s/^$1 *= *\\([^ ]*\\) *$/\\1/p" | head -n1
}
version="$(setting MARKETING_VERSION < "$config")"
build="$(setting CURRENT_PROJECT_VERSION < "$config")"

if [[ ! "$version" =~ ^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$ ]]; then
  echo "::error file=$config::MARKETING_VERSION '$version' isn't a MAJOR.MINOR.PATCH version like 1.2.3"
  exit 1
fi
if [[ ! "$build" =~ ^[1-9][0-9]*$ ]]; then
  echo "::error file=$config::CURRENT_PROJECT_VERSION '$build' isn't a whole number like 12"
  exit 1
fi

tag="v$version"
tag_exists=false
end="HEAD"
if git rev-parse -q --verify "refs/tags/$tag" >/dev/null; then
  tag_exists=true
  end="$tag"  # notes cover what the existing tag contains, not later commits
  if $check; then
    echo "::error file=$config::$version is already released. Run make bump part=patch (or minor, major) and commit it: merging releases the new version."
    exit 1
  fi
fi

# The newest release other than this one: this version and build must be above it.
previous="$(git tag --list 'v*' --sort=-v:refname | grep -vxF "$tag" | head -n1 || true)"
if [[ -n "$previous" ]]; then
  highest="$(printf '%s\n%s\n' "${previous#v}" "$version" | sort -V | tail -n1)"
  if [[ "$highest" != "$version" ]]; then
    echo "::error file=$config::$version is lower than the release $previous"
    exit 1
  fi
  previous_build="$(git show "$previous:$config" 2>/dev/null | setting CURRENT_PROJECT_VERSION || true)"
  if [[ -n "$previous_build" && "$build" -le "$previous_build" ]]; then
    echo "::error file=$config::build $build isn't above $previous's build $previous_build. make bump raises it."
    exit 1
  fi
fi

if $check; then
  echo "$tag (build $build) isn't released yet: merging this releases it."
  exit 0
fi

# What's in it: every commit since the previous release (or all of them, for the first).
range="$end"
[[ -n "$previous" ]] && range="$previous..$end"
commits="$(git log "$range" --no-merges --format='- %s (%h)')"
count="$(git rev-list --count --no-merges "$range")"

{
  echo "## Summary"
  echo
  if [[ -n "$previous" ]]; then
    echo "Version \`$version\` (build $build), $count commit(s) since $previous."
  else
    echo "Version \`$version\` (build $build), the first release ($count commits)."
  fi
  echo
  echo "Build it from this tag: see [Installation](https://github.com/$repo/tree/$tag#installation)."
  echo
  echo "## Commits"
  echo
  echo "$commits"
  echo
} > release-notes.md

{
  echo "version=$version"
  echo "build=$build"
  echo "tag=$tag"
  echo "tag_exists=$tag_exists"
  echo "previous=$previous"
} >> "$out"
