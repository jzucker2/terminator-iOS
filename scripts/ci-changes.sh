#!/usr/bin/env bash
# Says whether CI must build and test the app, as "app=true" or "app=false" (appended to
# GITHUB_OUTPUT when set). False only when everything since the last commit that passed CI is
# docs: Markdown files and docs/, which no build or test reads.
#
# The comparison is with the last passing commit, not the commit before: CI cancels a run when
# a newer push arrives, so a docs-only push can follow code that was never tested.
#
# Pull requests only (BASE_REF, HEAD_REF, REPO, HEAD_REPO set; GH_TOKEN for the API). Anything
# else, or anything unsure, says true.
set -euo pipefail

say() {
  echo "app=$1"
  if [[ -n "${GITHUB_OUTPUT:-}" ]]; then echo "app=$1" >>"$GITHUB_OUTPUT"; fi
  exit 0
}

[[ -n "${BASE_REF:-}" && -n "${HEAD_REF:-}" && -n "${REPO:-}" ]] || say true

# Start from the last commit of this pull request whose CI run passed (a skipped app job was
# itself a safe skip, so the chain holds), if it's still in this branch's history.
since=""
if [[ "${HEAD_REPO:-}" == "$REPO" ]]; then
  passed=$(gh api "repos/$REPO/actions/workflows/ci.yml/runs?branch=$HEAD_REF&event=pull_request&status=success&per_page=30" \
    --jq '.workflow_runs[].head_sha' 2>/dev/null || true)
  for sha in $passed; do
    if git merge-base --is-ancestor "$sha" HEAD 2>/dev/null; then
      since=$sha
      break
    fi
  done
fi
# Otherwise, everything the pull request changes.
if [[ -z "$since" ]]; then
  git fetch --no-tags --quiet origin "$BASE_REF"
  since=$(git merge-base "origin/$BASE_REF" HEAD)
fi
echo "Changes since $since:" >&2

changed=$(git diff --name-only "$since" HEAD)
echo "$changed" | sed 's/^/  /' >&2
[[ -n "$changed" ]] || say false

while IFS= read -r path; do
  case "$path" in
    *.md | docs/*) ;;
    *) say true ;;
  esac
done <<<"$changed"
say false
