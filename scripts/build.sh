#!/bin/bash
# Builds the release version into build/, signed only for this Mac, and checks it.
#   scripts/build.sh            prints where it is
# The build number comes from the version: 0.1.2 is 102. BUILD_NUMBER in the environment replaces it.
set -euo pipefail
cd "$(dirname "$0")/.."
version=$(sed -n 's/^ *MARKETING_VERSION: "\([0-9.]*\)".*/\1/p' project.yml)
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo "project.yml has no version like 1.2.3" >&2; exit 1; }
IFS=. read -r major minor patch <<<"$version"
number=${BUILD_NUMBER:-$((major * 10000 + minor * 100 + patch))}
xcodegen generate >&2
rm -rf build/Build/Products/Release
# Stripped of the debugging map before signing: it names the object files by their full path, the builder's home folder included.
# The .dSYM next to the app keeps everything for crash reports.
xcodebuild -project RabbitSDR.xcodeproj -scheme RabbitSDR -configuration Release -derivedDataPath build \
  CURRENT_PROJECT_VERSION="$number" DEPLOYMENT_POSTPROCESSING=YES STRIP_INSTALLED_PRODUCT=YES STRIP_STYLE=debugging build | grep -E "error:|BUILD" >&2
app=build/Build/Products/Release/RabbitSDR.app
# Not grep -q: it stops at the first hit, nm is cut off, and with pipefail that would look as if there were none.
! nm -pa "$app/Contents/MacOS/RabbitSDR" | grep " OSO " > /dev/null || { echo "the app still names the folders it was built in" >&2; exit 1; }
scripts/check-release.sh "$app" >&2
[ "$(plutil -extract CFBundleVersion raw "$app/Contents/Info.plist")" = "$number" ] || { echo "the build number isn't $number" >&2; exit 1; }
echo "$app"
