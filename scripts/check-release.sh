#!/bin/bash
# Checks that a built app is what the README says it is: sandboxed, self-contained and properly credited.
set -euo pipefail
app="$1"
fail() { echo "FAILED: $1" >&2; exit 1; }

codesign --verify --strict "$app" || fail "signature"
entitlements=$(codesign -d --entitlements - --xml "$app" 2>/dev/null | plutil -convert json -o - -)
for key in com.apple.security.app-sandbox com.apple.security.device.usb com.apple.security.device.serial com.apple.security.network.client; do
  grep -q "\"$key\":true" <<<"$entitlements" || fail "missing entitlement $key"
done
[ "$(grep -o 'com\.apple\.security\.[a-z.-]*' <<<"$entitlements" | sort -u | wc -l | tr -d ' ')" = 4 ] || fail "unexpected entitlements: $entitlements"

outside=$(otool -L "$app/Contents/MacOS/RabbitSDR" | tail -n +2 | awk '{print $1}' | grep -vE '^(/System/Library|/usr/lib)/' || true)
[ -z "$outside" ] || fail "depends on libraries that are not part of macOS: $outside"

for file in LICENSE THIRD-PARTY.txt dpdfnet8_8khz.onnx navaids.tsv satellites.json famous.json; do [ -s "$app/Contents/Resources/$file" ] || fail "missing $file"; done
echo "OK: sandboxed, only USB, serial ports and outgoing connections, no outside libraries, notices and noise filter included"
