#!/bin/sh
# Puts uBlock Origin Lite's own Safari build, unchanged, in uBlock/, where project.yml takes it from.
# For newer filter lists, take a newer VERSION and its SHA256 from https://github.com/uBlockOrigin/uBOL-home/releases.
set -e
VERSION=2026.1228.1533
SHA256=12d656e88777a71b850a0ba3b06ea8f41be9f21d8a071ee8869a2cd1b3162a9b
cd "$(dirname "$0")/.."
file="${TMPDIR:-/tmp}/ubol-$VERSION.zip"
curl -fsSL --retry 3 -o "$file" "https://github.com/uBlockOrigin/uBOL-home/releases/download/$VERSION/uBOLite_$VERSION.safari.zip"
echo "$SHA256  $file" | shasum -a 256 -c -
rm -rf uBlock
mkdir uBlock
unzip -q "$file" -d uBlock
test -f uBlock/manifest.json
test -f uBlock/LICENSE.txt
