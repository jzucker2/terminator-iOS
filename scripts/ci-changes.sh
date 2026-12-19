#!/usr/bin/env bash
# Says whether CI must build and test the app, as "app=true" or "app=false" (appended to
# GITHUB_OUTPUT when set). False only when everything since the last commit that passed CI is
# docs: Markdown files and docs/, which no build or test of the app reads (CI's Docs job builds
# the docs site from them every time).
#
# The comparison is with the last passing commit, not the commit before: CI cancels a run when
# a newer push arrives, so a docs-only push can follow code that was never tested.
#
# Pull requests only (BASE_REF, HEAD_REF, REPO, HEAD_REPO set; GH_TOKEN for the API). Anything
# else, or anything unsure, says true; so does any error (a failed fetch, say), since a wrong
# "false" lets untested code through. CI's app job also runs when this fails or says nothing.
set -euo pipefail

say() {
  trap - ERR
  echo "app=$1"
  if [[ -n "${GITHUB_OUTPUT:-}" ]]; then echo "app=$1" >>"$GITHUB_OUTPUT"; fi
  exit 0
}
trap 'echo "Couldn'"'"'t tell what changed; testing the app." >&2; say true' ERR

[[ -n "${BASE_REF:-}" && -n "${HEAD_REF:-}" && -n "${REPO:-}" ]] || say true

# Start from the last commit of this pull request whose CI run passed (a skipped app job was
# itself a safe skip, so the chain holds), if it's still in this branch's history.
since=""
if [[ "${HEAD_REPO:-}" == "$REPO" ]]; then
  # gh encodes the query (a branch name can hold # or &), and each run is checked again here, so
  # a filter the API ignored can't let a failed run through.
  runs=$(gh api --method GET "repos/$REPO/actions/workflows/ci.yml/runs" \
    -f branch="$HEAD_REF" -f event=pull_request -f status=success -F per_page=30 \
    --jq '.workflow_runs[] | [.head_branch, .event, .conclusion, .head_sha] | @tsv' 2>/dev/null || true)
  while IFS=$'\t' read -r branch event conclusion sha; do
    [[ "$branch" == "$HEAD_REF" && "$event" == pull_request && "$conclusion" == success ]] || continue
    if git merge-base --is-ancestor "$sha" HEAD 2>/dev/null; then
      since=$sha
      break
    fi
  done <<<"$runs"
fi
# Otherwise, everything the pull request changes.
if [[ -z "$since" ]]; then
  git fetch --no-tags --quiet origin "$BASE_REF"
  since=$(git merge-base "origin/$BASE_REF" HEAD)
fi
echo "Changes since $since:" >&2

# --no-renames lists both paths of a rename: a source file moved into docs/ still left the build.
changed=$(git diff --name-only --no-renames "$since" HEAD)
echo "$changed" | sed 's/^/  /' >&2
[[ -n "$changed" ]] || say false

while IFS= read -r path; do
  case "$path" in
    *.md | docs/*) ;;
    *) say true ;;
  esac
done <<<"$changed"
say false
