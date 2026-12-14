#!/usr/bin/env bash
# Mark the release with the highest version latest. Run by the Release workflow's Latest job,
# one at a time, after a run's release, with TAG set to the release that run made (or found).
#
# GitHub's list of releases can briefly leave out one just made, so this doesn't use it. It
# goes down the version tags on GitHub, highest first (each run pushes its tag just before
# making its release, and git shows tags at once), and looks each release up by its tag:
#
# - this run's own release must show up (it was just made): waited for, else the job fails;
# - a higher tag's release is waited for too: it's being made right now, and its own Latest
#   job may have been replaced by this one (only one waits at a time). If it still hasn't shown
#   up after the wait, its release failed: warned about, and the next tag down is tried;
# - only GitHub's "not found" counts as no release. Any other error (a timeout, a 5xx) is tried
#   again, and if it keeps failing the job fails rather than guess.
#
# Then it checks GitHub's answer for "latest", and tries again if it isn't the one it marked.
set -euo pipefail

: "${TAG:?set TAG to the release this run made}"
repo="${GITHUB_REPOSITORY:?}"
tries="${TRIES:-10}"
wait="${WAIT_SECONDS:-6}"
plain='^v(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$'
errors="$(mktemp)"
trap 'rm -f "$errors"' EXIT

# Prints yes (a published release), no (a draft or pre-release) or missing (GitHub says there's
# no release for the tag). Returns non-zero for any other error.
lookup() {
  local answer
  if answer="$(gh api "repos/$repo/releases/tags/$1" \
    --jq 'if .draft or .prerelease then "no" else "yes" end' 2>"$errors")"; then
    echo "$answer"
  elif grep -q "HTTP 404" "$errors"; then
    echo missing
  else
    return 1
  fi
}

# Waits until the tag's release shows up (yes or no), and prints that. Prints missing if it
# never does. Fails the job if GitHub keeps answering with errors.
settle() {
  local tag="$1" answer="" try
  for (( try = 1; try <= tries; try++ )); do
    if answer="$(lookup "$tag")"; then
      [[ "$answer" != missing ]] && { echo "$answer"; return 0; }
      echo "GitHub doesn't show the release $tag yet; trying again in ${wait}s." >&2
    else
      answer=error
      echo "Looking up the release $tag failed ($(head -c 200 "$errors")); trying again in ${wait}s." >&2
    fi
    (( try < tries )) && sleep "$wait"
  done
  if [[ "$answer" == error ]]; then
    echo "::error::Couldn't look up the release $tag: GitHub kept answering with errors. Rerun this job." >&2
    exit 1
  fi
  echo missing
}

# The tags, highest first. An assignment, so a failure here stops the script (set -e).
remote_tags="$(git ls-remote --tags --refs origin 'v*')"
tags="$(sed 's#.*refs/tags/##' <<< "$remote_tags" | grep -E "$plain" | sort -rV || true)"
if ! grep -qxF "$TAG" <<< "$tags"; then
  echo "::error::The tag $TAG isn't on GitHub (it has: ${tags//$'\n'/ }). Rerun this job."
  exit 1
fi

top=""
while read -r tag; do
  answer="$(settle "$tag")"
  if [[ "$answer" == yes ]]; then
    top="$tag"
    break
  fi
  if [[ "$tag" == "$TAG" ]]; then
    echo "::error::GitHub doesn't show this run's release $TAG ($answer): not marking any latest. Rerun this job."
    exit 1
  fi
  if [[ "$answer" == missing ]]; then
    echo "::warning::$tag is tagged but has no release: its release run failed? Rerun it. Trying the next tag down."
  fi
done <<< "$tags"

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
