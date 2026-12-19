#!/usr/bin/env bash
# Installs the pinned SwiftLint and XcodeGen into a folder (default build/tools) and prints the
# folders to put on PATH. CI uses it, so a new release of either can't change lint results or
# the generated project under a pull request. The versions are the ones docs/getting-started.md
# names; to move to new ones, change both here with their release zips' SHA-256 (shasum -a 256).
set -euo pipefail

SWIFTLINT_VERSION=0.65.1
SWIFTLINT_SHA256=c1e429b0599cf1b516f369a2d9ec04eaf0e436f3c12b637df8851fa52ff694d0
XCODEGEN_VERSION=2.49.1
XCODEGEN_SHA256=85a9fc411a8d0c1679093b9cd56f6cc4d6b360758eb8a0819cc730e10730f63b

dest=${1:-build/tools}
mkdir -p "$dest"
dest=$(cd "$dest" && pwd)

fetch() { # url sha256 file
  curl -fsSL --retry 3 -o "$3" "$1"
  echo "$2  $3" | shasum -a 256 -c - >/dev/null || { echo "Checksum mismatch for $1" >&2; exit 1; }
}

fetch "https://github.com/realm/SwiftLint/releases/download/$SWIFTLINT_VERSION/portable_swiftlint.zip" \
  "$SWIFTLINT_SHA256" "$dest/swiftlint.zip"
unzip -qo "$dest/swiftlint.zip" swiftlint -d "$dest/swiftlint"

fetch "https://github.com/yonaskolb/XcodeGen/releases/download/$XCODEGEN_VERSION/xcodegen.zip" \
  "$XCODEGEN_SHA256" "$dest/xcodegen.zip"
unzip -qo "$dest/xcodegen.zip" -d "$dest"  # xcodegen/bin, and the presets it reads from xcodegen/share

rm "$dest/swiftlint.zip" "$dest/xcodegen.zip"
echo "$dest/swiftlint"
echo "$dest/xcodegen/bin"
