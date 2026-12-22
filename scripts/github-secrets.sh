#!/bin/bash
# Gives the release workflow its keys, as secrets of the "release" environment on GitHub.
#
#   scripts/github-secrets.sh --check   packs everything and tries it in a throwaway keychain; sends nothing
#   scripts/github-secrets.sh           does that, then sets the secrets
#
# Takes the certificates from the login keychain, their private keys from the files *.key in SIGNING_KEYS, and the
# API key and the profile from where release.env says they are. Prints none of them.
set -euo pipefail
cd "$(dirname "$0")/.."
die() { echo "ERROR: $*" >&2; exit 1; }
source release.env
: "${TEAM_ID:?set it in release.env}" "${SIGNING_KEYS:?set it in release.env}" "${ASC_KEY_JSON:?set it in release.env}" "${APP_STORE_PROFILE:?set it in release.env}"
REPO=lgibelli/rabbitsdr-app
ssl=/usr/bin/openssl          # macOS can't import what newer versions write
umask 077
# security takes passwords only as arguments, which every program on this Mac can read in the list of processes. Given as a
# command on its standard input by printf, which is part of bash, they never appear there. It splits commands at spaces.
secretly() {
  for a in "$@"; do [[ "$a" != *[[:space:]]* ]] || { echo "a space can't be passed to security: $a" >&2; return 1; }; done
  printf '%s\n' "$*" | security -i
}
work=$(mktemp -d); trap 'security delete-keychain "$work/try.keychain-db" 2>/dev/null || true; rm -rf "$work"' EXIT
password=$($ssl rand -hex 24)

# Splits certificates into files of one each.
split() { awk -v to="$1" '/BEGIN CERT/ { n++ } { print > (to "-" n ".pem") }'; }
security find-certificate -a -p > "$work/all.pem"; security find-certificate -a -p /Library/Keychains/System.keychain >> "$work/all.pem"
split "$work/any" < "$work/all.pem"

pack() {   # name of the certificate, file to write
  local cert="" key="" f
  for f in "$work"/any-*.pem; do
    $ssl x509 -in "$f" -noout -subject 2>/dev/null | grep -qE "($1).*$TEAM_ID" && $ssl x509 -in "$f" -noout -checkend 2592000 >/dev/null || continue
    for k in "$SIGNING_KEYS"/*.key; do
      if [ "$($ssl x509 -in "$f" -noout -pubkey)" = "$($ssl pkey -in "$k" -pubout 2>/dev/null)" ]; then cert=$f; key=$k; fi
    done
  done
  [ -n "$cert" ] || die "no certificate '$1' valid for another 30 days with its private key in $SIGNING_KEYS"
  # The certificate above it, which a fresh Mac may not have: the one with the key that signed this one.
  local above=""
  signer=$($ssl x509 -in "$cert" -noout -text | grep -A1 "Authority Key Identifier" | tail -1 | sed 's/keyid://; s/ //g')
  for f in "$work"/any-*.pem; do
    if [ "$($ssl x509 -in "$f" -noout -text 2>/dev/null | grep -A1 "Subject Key Identifier" | tail -1 | sed 's/ //g')" = "$signer" ]; then above=$f; fi
  done
  [ -n "$above" ] || die "the certificate that issued '$1' isn't in the keychain"
  # From the environment, so that other programs on this Mac can't read it in the list of processes.
  P12_PASS=$password $ssl pkcs12 -export -inkey "$key" -in "$cert" -certfile "$above" -out "$2" -passout env:P12_PASS
}
pack "Developer ID Application" "$work/download.p12"
pack "Apple Distribution" "$work/app.p12"
pack "Mac Installer Distribution|3rd Party Mac Developer Installer" "$work/installer.p12"

secretly create-keychain -p "$password" "$work/try.keychain-db"
for p in download app installer; do secretly import "$work/$p.p12" -k "$work/try.keychain-db" -P "$password" >/dev/null; done
security find-identity -v -p basic "$work/try.keychain-db" | sed -E 's/[0-9A-F]{40} //'
[ "$(security find-identity -v -p basic "$work/try.keychain-db" | grep -c "$TEAM_ID")" = 3 ] || die "not all three identities work"

id=$(plutil -extract key_id raw "$ASC_KEY_JSON")
[ -f "$HOME/.appstoreconnect/private_keys/AuthKey_$id.p8" ] || die "the API key isn't in ~/.appstoreconnect/private_keys"
[ -f "$APP_STORE_PROFILE" ] || die "no profile at $APP_STORE_PROFILE"
if [ "${1:-}" = --check ]; then echo "Everything is there. Nothing was sent."; exit; fi

put() { gh secret set "$1" --repo "$REPO" --env release; }
base64 < "$work/download.p12" | put MACOS_CERT_P12_BASE64
printf '%s' "$password" | put MACOS_CERT_PASSWORD
base64 < "$work/app.p12" | put MAS_APP_P12_BASE64
base64 < "$work/installer.p12" | put MAS_INSTALLER_P12_BASE64
printf '%s' "$password" | put MAS_P12_PASSWORD
base64 < "$APP_STORE_PROFILE" | put MAS_PROFILE_BASE64
base64 < "$HOME/.appstoreconnect/private_keys/AuthKey_$id.p8" | put APPLE_API_KEY_B64
printf '%s' "$id" | put APPLE_API_KEY_ID
plutil -extract issuer_id raw "$ASC_KEY_JSON" | tr -d '\n' | put APPLE_API_ISSUER
gh secret list --repo "$REPO" --env release
