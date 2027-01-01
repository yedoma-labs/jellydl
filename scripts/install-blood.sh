#!/usr/bin/env bash
# Installs the pinned Blood compiler on a GitHub runner and checks the archive against the release checksums.
set -euo pipefail
version=0.0.30
case "$(uname -sm)" in
  "Linux x86_64") host=linux-x86_64 ;;
  "Linux aarch64") host=linux-arm64 ;;
  "Darwin arm64") host=macos-arm64 ;;
  *) echo "no Blood compiler for $(uname -sm)" >&2; exit 1 ;;
esac
base="https://github.com/anomalyco/blood/releases/download/v$version"
archive="$RUNNER_TEMP/blood.tar.gz"
sums="$RUNNER_TEMP/SHA256SUMS.txt"
curl -fsSL -o "$archive" "$base/blood-$version-$host.tar.gz"
curl -fsSL -o "$sums" "$base/SHA256SUMS.txt"
line=$(grep "blood-$version-$host.tar.gz" "$sums")
echo "$line" | sed "s|  .*|  $archive|" | shasum -a 256 -c -
mkdir "$RUNNER_TEMP/blood"
tar -xzf "$archive" -C "$RUNNER_TEMP/blood"
echo "$RUNNER_TEMP/blood" >> "$GITHUB_PATH"
