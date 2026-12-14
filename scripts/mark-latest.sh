#!/usr/bin/env bash
# Mark the release with the highest version latest. Run by the Release workflow's Latest job,
# one at a time, after a run's release, with TAG set to the release that run made (or found).
#
# GitHub's list of releases can briefly leave out one just made, so this doesn't use it. It
# goes down the version tags on GitHub, highest first (each run pushes its tag before making
# its release, and git shows tags at once), and takes the first whose release exists: looked
# up by its tag, and waited for when it's this run's own. A higher tag whose release is still
# being made is skipped; that run's own Latest job comes after it and marks it. Then it checks
# GitHub's answer for "latest", and tries again if it isn't the one it marked.
set -euo pipefail

: "${TAG:?set TAG to the release this run made}"
repo="${GITHUB_REPOSITORY:?}"
tries="${TRIES:-10}"
wait="${WAIT_SECONDS:-6}"
plain='^v(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$'

# Prints "yes" for a published release (not a draft or pre-release), "no" for another kind,
# and nothing when there's no release for the tag (yet).
published() {
  gh release view "$1" --repo "$repo" --json isDraft,isPrerelease \
    --jq 'if .isDraft or .isPrerelease then "no" else "yes" end' 2>/dev/null || true
}

# This run's own release first: it exists, but GitHub may not show it yet.
for (( try = 1; ; try++ )); do
  [[ "$(published "$TAG")" == "yes" ]] && break
  if (( try >= tries )); then
    echo "::error::GitHub doesn't show the release $TAG after $tries tries: not marking any latest. Rerun this job."
    exit 1
  fi
  echo "GitHub doesn't show the release $TAG yet; trying again in ${wait}s."
  sleep "$wait"
done

top=""
while read -r tag; do
  if [[ "$tag" == "$TAG" || "$(published "$tag")" == "yes" ]]; then
    top="$tag"
    break
  fi
done < <(git ls-remote --tags --refs origin 'v*' | sed 's#.*refs/tags/##' | grep -E "$plain" | sort -rV)
top="${top:-$TAG}"  # the tag list can't lack TAG (its release exists), but never mark nothing

for (( try = 1; ; try++ )); do
  gh release edit "$top" --repo "$repo" --latest >/dev/null
  latest="$(gh api "repos/$repo/releases/latest" --jq .tag_name 2>/dev/null || true)"
  if [[ "$latest" == "$top" ]]; then
    echo "$top is the latest release."
    if [[ -n "${GITHUB_STEP_SUMMARY:-}" ]]; then
      echo "$top is the latest release." >> "$GITHUB_STEP_SUMMARY"
    fi
    exit 0
  fi
  if (( try >= tries )); then
    echo "::error::Couldn't make $top the latest release (GitHub says ${latest:-none is}). Rerun this job."
    exit 1
  fi
  echo "GitHub says ${latest:-no release} is latest, not $top; trying again in ${wait}s."
  sleep "$wait"
done
