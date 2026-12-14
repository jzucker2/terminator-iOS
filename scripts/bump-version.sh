#!/usr/bin/env bash
# Raise the app's version (MARKETING_VERSION) and build number (CURRENT_PROJECT_VERSION) in
# Config/Base.xcconfig. Merging the change to master releases it.
#
#   scripts/bump-version.sh patch|minor|major
#   scripts/bump-version.sh 1.2.3
set -euo pipefail

config="Config/Base.xcconfig"
part="${1:-}"

current="$(sed -n 's/^MARKETING_VERSION *= *\([^ ]*\) *$/\1/p' "$config" | head -n1)"
build="$(sed -n 's/^CURRENT_PROJECT_VERSION *= *\([^ ]*\) *$/\1/p' "$config" | head -n1)"
IFS=. read -r major minor patch <<< "$current"

case "$part" in
  major) next="$((major + 1)).0.0" ;;
  minor) next="$major.$((minor + 1)).0" ;;
  patch) next="$major.$minor.$((patch + 1))" ;;
  *)
    if [[ "$part" =~ ^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$ ]]; then
      next="$part"
    else
      echo "usage: make bump part=patch|minor|major  (or version=1.2.3)" >&2
      exit 1
    fi
    ;;
esac

# perl -pi works the same on macOS and Linux (sed -i doesn't).
perl -pi -e "s/^MARKETING_VERSION *=.*/MARKETING_VERSION = $next/; s/^CURRENT_PROJECT_VERSION *=.*/CURRENT_PROJECT_VERSION = $((build + 1))/" "$config"
echo "Now at $next (build $((build + 1))). Commit $config; merging to master releases it."
