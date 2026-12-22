#!/bin/bash
# The download: the app, signed with a Developer ID, notarized and stapled, in a disk image.
#
#   scripts/release.sh            into build/release/: RabbitSDR-<version>.dmg, RabbitSDR.dmg (the same, a name that
#                                 stays), notes.md (this version's part of the changelog), the debug symbols
#   scripts/release.sh --upload   puts those on a *draft* GitHub release for a person to read and publish
#
# Needs release.env (see release.env.example) or the same names in the environment, where APPLE_API_KEY_ID and
# APPLE_API_ISSUER can stand in for ASC_KEY_JSON. Each step checks its own result.
set -euo pipefail
cd "$(dirname "$0")/.."
say() { printf '\n==> %s\n' "$*"; }
die() { printf '\nERROR: %s\n' "$*" >&2; exit 1; }
[ -f release.env ] && source release.env

REPO=lgibelli/rabbitsdr-app
OUT=build/release
version=$(sed -n 's/^ *MARKETING_VERSION: "\([0-9.]*\)".*/\1/p' project.yml)
tag="v$version"
dmg="$OUT/RabbitSDR-$version.dmg"
head=$(git rev-parse HEAD)

upload() {
  for f in "$dmg" "$OUT/RabbitSDR.dmg" "$OUT/notes.md" "$OUT/commit"; do [ -f "$f" ] || die "$f is missing: run scripts/release.sh first"; done
  [ "$(cat "$OUT/commit")" = "$head" ] || die "$OUT was made from another commit than HEAD"
  git fetch -q origin main
  git merge-base --is-ancestor "$head" origin/main || die "$head isn't on main, and the release's tag will point at it"
  if gh release view "$tag" --repo "$REPO" >/dev/null 2>&1; then
    # People may have downloaded a published one, so a new build needs a new version.
    [ "$(gh release view "$tag" --repo "$REPO" --json isDraft --jq .isDraft)" = true ] || die "$tag is published: raise the version"
    gh release upload "$tag" --repo "$REPO" --clobber "$dmg" "$OUT/RabbitSDR.dmg"
    gh release edit "$tag" --repo "$REPO" --target "$head" --notes-file "$OUT/notes.md" >/dev/null
  else
    gh release create "$tag" --repo "$REPO" --draft --target "$head" --title "RabbitSDR $version" --notes-file "$OUT/notes.md" "$dmg" "$OUT/RabbitSDR.dmg"
  fi
  gh release view "$tag" --repo "$REPO" --json url,isDraft,assets --jq '"\(.url) (draft: \(.isDraft)): \([.assets[].name] | join(", "))"'
}
case "${1:-}" in --upload) upload; exit ;; "") ;; *) die "unknown option $1" ;; esac

: "${TEAM_ID:?set TEAM_ID in release.env}"
if [ -n "${ASC_KEY_JSON:-}" ]; then
  APPLE_API_KEY_ID=$(plutil -extract key_id raw "$ASC_KEY_JSON")
  APPLE_API_ISSUER=$(plutil -extract issuer_id raw "$ASC_KEY_JSON")
fi
: "${APPLE_API_KEY_ID:?set ASC_KEY_JSON in release.env}" "${APPLE_API_ISSUER:?set ASC_KEY_JSON in release.env}"
api_key="$HOME/.appstoreconnect/private_keys/AuthKey_$APPLE_API_KEY_ID.p8"
[ -f "$api_key" ] || die "the API key isn't in ~/.appstoreconnect/private_keys"
identity=$(security find-identity -v -p codesigning | sed -n "s/.*\"\(Developer ID Application: .* ($TEAM_ID)\)\"\$/\1/p" | head -1)
[ -n "$identity" ] || die "no Developer ID Application certificate of team $TEAM_ID in the keychain"
[ -z "$(git status --porcelain)" ] || die "there are uncommitted changes, and a release is built from a commit"
notes=$(awk -v want="## [$version]" 'index($0, want) == 1 { on = 1; next } on && (/^## / || /^\[[^]]*\]: /) { exit } on' CHANGELOG.md | sed '/./,$!d')
[ -n "$notes" ] || die "CHANGELOG.md has no part for $version"

notarize() {
  local log; log=$(xcrun notarytool submit "$1" --key "$api_key" --key-id "$APPLE_API_KEY_ID" --issuer "$APPLE_API_ISSUER" --wait --timeout 30m 2>&1) || true
  echo "$log" | grep -E "id:|status:" | sort -u
  grep -q "status: Accepted" <<<"$log" || die "Apple didn't notarize $1"
}
# The ticket comes over the network, which may fail now and then.
staple() { for _ in 1 2 3; do xcrun stapler staple "$1" >/dev/null && xcrun stapler validate "$1" >/dev/null && return; sleep 20; done; die "no ticket for $1"; }

say "Build $version"
app=$(scripts/build.sh)
rm -rf "$OUT" && mkdir -p "$OUT/image"

say "Sign as $identity"
codesign --force --timestamp --options runtime --sign "$identity" --entitlements App/RabbitSDR.entitlements "$app"
scripts/check-release.sh "$app"

say "Notarize the app"
ditto -c -k --keepParent "$app" "$OUT/app.zip"
notarize "$OUT/app.zip"
rm "$OUT/app.zip"
staple "$app"

say "Disk image"
ditto "$app" "$OUT/image/RabbitSDR.app"
ln -s /Applications "$OUT/image/Applications"
for _ in 1 2 3; do hdiutil create -quiet -volname RabbitSDR -srcfolder "$OUT/image" -ov -format UDZO "$dmg" && break; sleep 5; done
rm -rf "$OUT/image"
codesign --force --timestamp --sign "$identity" "$dmg"
notarize "$dmg"
staple "$dmg"

say "Check it the way a download is checked"
at=$(mktemp -d)
trap 'eject; rmdir "$at" 2>/dev/null' EXIT
# Gatekeeper may still be reading the image for some seconds.
eject() { for _ in 1 2 3 4 5 6; do hdiutil detach "$at" -quiet 2>/dev/null && return; sleep 5; done; hdiutil detach "$at" -force -quiet; }
hdiutil attach "$dmg" -nobrowse -readonly -quiet -mountpoint "$at"
verdict=$(spctl -a -vv -t execute "$at/RabbitSDR.app" 2>&1 || true)
stapled=yes; xcrun stapler validate "$at/RabbitSDR.app" >/dev/null 2>&1 || stapled=no
eject; rmdir "$at"; trap - EXIT
echo "$verdict"
[[ "$verdict" == *accepted*"Notarized Developer ID"* ]] || die "Gatekeeper doesn't accept the app in the image"
[ "$stapled" = yes ] || die "the app in the image has no ticket"

cp "$dmg" "$OUT/RabbitSDR.dmg"
ditto -c -k --keepParent build/Build/Products/Release/RabbitSDR.app.dSYM "$OUT/RabbitSDR-$version-symbols.zip"
printf '%s\n' "$notes" > "$OUT/notes.md"
echo "$head" > "$OUT/commit"
say "Done: $dmg. Next: scripts/release.sh --upload, which makes a draft release"
