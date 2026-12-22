#!/bin/bash
# The Mac App Store build: the same app, signed for the store and packed as an installer package.
#
#   scripts/app-store.sh            makes build/app-store/RabbitSDR-<version>-<build>.pkg and has Apple validate it
#   scripts/app-store.sh --upload   and uploads it. After processing it is in TestFlight.
#
# App Store Connect takes each build number once. BUILD_RUN is put after it: BUILD_RUN=2 makes 0.1.2 build 102.2.
# Needs release.env (see release.env.example) or the same names in the environment, where APPLE_API_KEY_ID and
# APPLE_API_ISSUER can stand in for ASC_KEY_JSON; and once, scripts/app-store-setup.py.
set -euo pipefail
cd "$(dirname "$0")/.."
say() { printf '\n==> %s\n' "$*"; }
die() { printf '\nERROR: %s\n' "$*" >&2; exit 1; }
upload=false
case "${1:-}" in --upload) upload=true ;; "") ;; *) die "unknown option $1" ;; esac
[ -f release.env ] && source release.env
: "${TEAM_ID:?set it in release.env}" "${APP_STORE_BUNDLE_ID:?set it in release.env}" "${APP_STORE_PROFILE:?set it in release.env}"
if [ -n "${ASC_KEY_JSON:-}" ]; then
  APPLE_API_KEY_ID=$(plutil -extract key_id raw "$ASC_KEY_JSON")
  APPLE_API_ISSUER=$(plutil -extract issuer_id raw "$ASC_KEY_JSON")
fi
: "${APPLE_API_KEY_ID:?set ASC_KEY_JSON in release.env}" "${APPLE_API_ISSUER:?set ASC_KEY_JSON in release.env}"
[ -f "$HOME/.appstoreconnect/private_keys/AuthKey_$APPLE_API_KEY_ID.p8" ] || die "the API key isn't in ~/.appstoreconnect/private_keys"
[ -f "$APP_STORE_PROFILE" ] || die "no provisioning profile at $APP_STORE_PROFILE"
identity() { security find-identity -v -p basic | sed -nE "s/.*\"(($1): .*\($TEAM_ID\))\"\$/\1/p" | head -1; }
sign_app=$(identity "Apple Distribution")
sign_pkg=$(identity "Mac Installer Distribution|3rd Party Mac Developer Installer")
[ -n "$sign_app" ] || die "no Apple Distribution certificate of team $TEAM_ID in the keychain"
[ -n "$sign_pkg" ] || die "no Mac Installer Distribution certificate of team $TEAM_ID in the keychain"
[ -z "$(git status --porcelain)" ] || die "there are uncommitted changes, and a release is built from a commit"

work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
security cms -D -i "$APP_STORE_PROFILE" > "$work/profile.plist"
[ "$(plutil -extract 'Entitlements.com\.apple\.application-identifier' raw "$work/profile.plist")" = "$TEAM_ID.$APP_STORE_BUNDLE_ID" ] \
  || die "the profile is for another app"

version=$(sed -n 's/^ *MARKETING_VERSION: "\([0-9.]*\)".*/\1/p' project.yml)
IFS=. read -r major minor patch <<<"$version"
number=$((major * 10000 + minor * 100 + patch))${BUILD_RUN:+.$BUILD_RUN}
say "Build $version ($number)"
app=$(BUILD_NUMBER=$number scripts/build.sh)
[ "$(plutil -extract CFBundleIdentifier raw "$app/Contents/Info.plist")" = "$APP_STORE_BUNDLE_ID" ] || die "the app has another bundle id"

say "Sign as $sign_app"
# Once installed everything belongs to root, so everybody has to be able to read it.
install -m 644 "$APP_STORE_PROFILE" "$app/Contents/embedded.provisionprofile"
cp App/RabbitSDR.entitlements "$work/store.entitlements"
plutil -insert 'com\.apple\.application-identifier' -string "$TEAM_ID.$APP_STORE_BUNDLE_ID" "$work/store.entitlements"
plutil -insert 'com\.apple\.developer\.team-identifier' -string "$TEAM_ID" "$work/store.entitlements"
xattr -cr "$app"
codesign --force --timestamp --options runtime --sign "$sign_app" --entitlements "$work/store.entitlements" "$app"
scripts/check-release.sh "$app"
hidden=$(find "$app" \( -type d ! -perm -o+rx \) -o \( ! -type d ! -perm -o+r \))
[ -z "$hidden" ] || die "only root could read these once installed: $hidden"

say "Pack, signed as $sign_pkg"
mkdir -p build/app-store
pkg="build/app-store/RabbitSDR-$version-$number.pkg"
rm -f "$pkg"
productbuild --component "$app" /Applications --sign "$sign_pkg" "$pkg"
pkgutil --check-signature "$pkg" | sed -n 2p

# altool says "success" with its exit status even when Apple refuses, so its words decide.
ask_apple() {
  xcrun altool "$1" -f "$pkg" -t macos --apiKey "$APPLE_API_KEY_ID" --apiIssuer "$APPLE_API_ISSUER" 2>&1 | tee "$work/log" || true
  grep -q "$2" "$work/log" || die "App Store Connect refused it, see above"
}
say "Have App Store Connect validate it"
ask_apple --validate-app "No errors validating"
if $upload; then
  say "Upload"
  ask_apple --upload-app "No errors uploading"
  say "Uploaded $version ($number). TestFlight has it once it is processed, usually within the hour"
else
  say "Valid: $pkg. scripts/app-store.sh --upload sends it"
fi
