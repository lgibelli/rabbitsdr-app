#!/bin/bash
# For the release workflow only: puts the certificates into a keychain of their own and the API key and the
# profile into files, all from the environment.   scripts/ci-keys.sh <variables with a .p12 in base64>...
set -euo pipefail
: "${GITHUB_ACTIONS:?this is for GitHub Actions}" "${RUNNER_TEMP:?}"
keychain="$RUNNER_TEMP/release.keychain-db"
if [ "${1:-}" = --remove ]; then
  rm -rf ~/.appstoreconnect "$RUNNER_TEMP/store.provisionprofile" "$RUNNER_TEMP/import.p12"
  security delete-keychain "$keychain" 2>/dev/null || true
  exit
fi
for name in "$@" P12_PASSWORD APPLE_API_KEY_B64 APPLE_API_KEY_ID; do
  [ -n "${!name:-}" ] || { echo "::error::the secret for $name is not set (scripts/github-secrets.sh sets them all)"; exit 1; }
done
# security takes passwords only as arguments, which every program on this Mac can read in the list of processes. Given as a
# command on its standard input by printf, which is part of bash, they never appear there. It splits commands at spaces.
secretly() {
  for a in "$@"; do [[ "$a" != *[[:space:]]* ]] || { echo "a space can't be passed to security: $a" >&2; return 1; }; done
  printf '%s\n' "$*" | security -i
}
umask 077
# An unpacked certificate doesn't stay behind when an import fails.
trap 'rm -f "$RUNNER_TEMP/import.p12"' EXIT
password=$(openssl rand -base64 24)
secretly create-keychain -p "$password" "$keychain"
security set-keychain-settings -lut 7200 "$keychain"
secretly unlock-keychain -p "$password" "$keychain"
for name in "$@"; do
  printf '%s' "${!name}" | base64 --decode > "$RUNNER_TEMP/import.p12"
  secretly import "$RUNNER_TEMP/import.p12" -k "$keychain" -P "$P12_PASSWORD" -T /usr/bin/codesign -T /usr/bin/productbuild >/dev/null
  rm "$RUNNER_TEMP/import.p12"
done
secretly set-key-partition-list -S apple-tool:,apple:,codesign: -s -k "$password" "$keychain" >/dev/null
security list-keychains -d user -s "$keychain" $(security list-keychains -d user | tr -d '"')
security find-identity -v -p basic "$keychain"
mkdir -p ~/.appstoreconnect/private_keys
printf '%s' "$APPLE_API_KEY_B64" | base64 --decode > ~/.appstoreconnect/private_keys/"AuthKey_$APPLE_API_KEY_ID.p8"
if [ -n "${PROFILE_BASE64:-}" ]; then printf '%s' "$PROFILE_BASE64" | base64 --decode > "$RUNNER_TEMP/store.provisionprofile"; fi
