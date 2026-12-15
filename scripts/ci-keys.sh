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
umask 077
# An unpacked certificate doesn't stay behind when an import fails.
trap 'rm -f "$RUNNER_TEMP/import.p12"' EXIT
password=$(openssl rand -base64 24)
security create-keychain -p "$password" "$keychain"
security set-keychain-settings -lut 7200 "$keychain"
security unlock-keychain -p "$password" "$keychain"
for name in "$@"; do
  printf '%s' "${!name}" | base64 --decode > "$RUNNER_TEMP/import.p12"
  # security takes passwords only on its command line. The runner is a machine of its own for this one job.
  security import "$RUNNER_TEMP/import.p12" -k "$keychain" -P "$P12_PASSWORD" -T /usr/bin/codesign -T /usr/bin/productbuild >/dev/null
  rm "$RUNNER_TEMP/import.p12"
done
security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k "$password" "$keychain" >/dev/null
security list-keychains -d user -s "$keychain" $(security list-keychains -d user | tr -d '"')
security find-identity -v -p basic "$keychain"
mkdir -p ~/.appstoreconnect/private_keys
printf '%s' "$APPLE_API_KEY_B64" | base64 --decode > ~/.appstoreconnect/private_keys/"AuthKey_$APPLE_API_KEY_ID.p8"
if [ -n "${PROFILE_BASE64:-}" ]; then printf '%s' "$PROFILE_BASE64" | base64 --decode > "$RUNNER_TEMP/store.provisionprofile"; fi
