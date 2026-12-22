#!/bin/bash
# Puts one known version of XcodeGen into a folder outside the repo and prints where the program is.
#   scripts/get-xcodegen.sh FOLDER
# It runs beside the signing keys, so whatever is newest that day won't do. To raise it, change the version and the
# checksum that GitHub shows beside xcodegen.zip on the release.
set -euo pipefail
version=2.49.1
sum=85a9fc411a8d0c1679093b9cd56f6cc4d6b360758eb8a0819cc730e10730f63b
folder="$1"
mkdir -p "$folder"
curl -fsSL --retry 3 -o "$folder/xcodegen.zip" "https://github.com/yonaskolb/XcodeGen/releases/download/$version/xcodegen.zip"
echo "$sum  $folder/xcodegen.zip" | shasum -a 256 -c - >&2
unzip -q -o "$folder/xcodegen.zip" -d "$folder"
echo "$folder/xcodegen/bin"
