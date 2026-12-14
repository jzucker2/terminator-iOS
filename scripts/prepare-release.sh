#!/usr/bin/env bash
# Check the app's version and write the release notes for it.
#
# The version is MARKETING_VERSION in Config/Base.xcconfig, and the build number is
# CURRENT_PROJECT_VERSION. Run from the repo root with full history and tags.
#
#   scripts/prepare-release.sh          for the Release workflow: writes version, build, tag,
#                                       tag_exists and previous to $GITHUB_OUTPUT, and
#                                       the notes to release-notes.md
#   scripts/prepare-release.sh --check  for a pull request: also fails if the version is
#                                       already released, since merging it must release it
#
# Fails if the version isn't MAJOR.MINOR.PATCH, or the build number isn't above the build of
# the release below it. With --check, also if the version isn't above every release and above
# the version on $BASE_REF (default origin/master), which a merge may have bumped before its
# release exists. In the workflow, also if the version is already released from another
# commit: a merge that reused a version. Locally: scripts/prepare-release.sh --check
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
  # On a push to master, every merge bumps the version, so a tag on another commit means this
  # merge reused a released version (two pull requests bumped to the same one) or didn't bump.
  # Fail loudly rather than skip it: the changes need a new version to be released.
  tagged="$(git rev-list -n1 "$tag")"
  if [[ "${GITHUB_EVENT_NAME:-}" == "push" && "$tagged" != "$(git rev-parse HEAD)" ]]; then
    echo "::error file=$config::$version was already released from ${tagged:0:7}, and this push has it again. Run make bump on master and merge it to release these changes."
    exit 1
  fi
fi

if $check; then
  base_ref="${BASE_REF:-origin/master}"
  base_version="$(git show "$base_ref:$config" 2>/dev/null | setting MARKETING_VERSION || true)"
  base_build="$(git show "$base_ref:$config" 2>/dev/null | setting CURRENT_PROJECT_VERSION || true)"
  # The same version and build as master's are fine only before the first release: master's
  # then were never released, and this merge releases them. Afterwards master's are released
  # (or about to be), so this one must be above both.
  released_before=false
  [[ -n "$(git tag --list 'v*')" ]] && released_before=true
  if [[ -n "$base_version" ]]; then
    highest="$(printf '%s\n%s\n' "$base_version" "$version" | sort -V | tail -n1)"
    if [[ "$highest" != "$version" ]] || { [[ "$base_version" == "$version" ]] && $released_before; }; then
      echo "::error file=$config::$version isn't above $base_ref's version $base_version, which merged after this branch bumped. Update the branch and run make bump again."
      exit 1
    fi
  fi
  if [[ "$base_build" =~ ^[0-9]+$ ]]; then
    if (( build < base_build )) || { (( build == base_build )) && $released_before; }; then
      echo "::error file=$config::build $build isn't above $base_ref's build $base_build, which merged after this branch bumped. Update the branch and run make bump again."
      exit 1
    fi
  fi
fi

# Releases are made per merge, and their runs can finish out of order (or be rerun later), so
# the release workflow may release a version below the newest tag: that merge's own version.
# A pull request (--check) must be above every release, since merging it releases it.
newest="$(git tag --list 'v*' --sort=-v:refname | grep -vxF "$tag" | head -n1 || true)"
if $check && [[ -n "$newest" ]]; then
  highest="$(printf '%s\n%s\n' "${newest#v}" "$version" | sort -V | tail -n1)"
  if [[ "$highest" != "$version" ]]; then
    echo "::error file=$config::$version is lower than the release $newest. Run make bump to go above it."
    exit 1
  fi
fi

# The release just below this version: the notes start there, and the build number must be
# above its build.
previous=""
while read -r candidate; do
  [[ -z "$candidate" || "$candidate" == "$tag" ]] && continue
  lower="$(printf '%s\n%s\n' "${candidate#v}" "$version" | sort -V | head -n1)"
  if [[ "$lower" == "${candidate#v}" ]]; then
    previous="$candidate"
    break
  fi
done < <(git tag --list 'v*' --sort=-v:refname)

if [[ -n "$previous" ]]; then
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
