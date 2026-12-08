#!/usr/bin/env bash
# Checks release APKs are signed properly.
# Usage: scripts/check-apk-signer.sh app1.apk [more.apk ...]
# Environment: NEW_KS NEW_KS_PASS NEW_KEY_ALIAS (the release key), optional APKSIGNER, KEYTOOL,
#   ROTATED=1 when the APKs were re-signed with sign-with-rotation.sh.
# - Always: the APK must verify and carry the release key's certificate.
# - Without rotation: no "Android Debug" certificate may appear at all.
# - With rotation: the old (debug) cert may appear, but the release cert must be the newest
#   signer (APK Signature Scheme v3 must verify and the release cert must be listed last).
set -euo pipefail
[ "$#" -ge 1 ] || { echo "usage: $0 file.apk [...]" >&2; exit 2; }
if [ -z "${APKSIGNER:-}" ]; then
  sdk="${ANDROID_HOME:-${ANDROID_SDK_ROOT:-${LOCALAPPDATA:-}/Android/Sdk}}"
  command -v cygpath >/dev/null 2>&1 && sdk=$(cygpath -u "$sdk")
  APKSIGNER=$(ls -d "$sdk"/build-tools/*/apksigner{,.bat} 2>/dev/null | sort -V | tail -1 || true)
  [ -n "$APKSIGNER" ] || { echo "::error::apksigner not found (set APKSIGNER)" >&2; exit 2; }
fi
KEYTOOL="${KEYTOOL:-keytool}"
want=$("$KEYTOOL" -list -v -keystore "$NEW_KS" -storepass:env NEW_KS_PASS -alias "$NEW_KEY_ALIAS" \
  | tr -d '\r' | sed -n 's/^[[:space:]]*SHA256:[[:space:]]*//p' | head -1 | tr -d ':' | tr 'A-F' 'a-f')
[ -n "$want" ] || { echo "::error::could not read the release key fingerprint" >&2; exit 1; }
echo "Release key SHA-256: $want"

for f in "$@"; do
  out=$("$APKSIGNER" verify --verbose --print-certs "$f" | tr -d '\r') || { echo "::error::$f does not verify"; exit 1; }
  echo "== $f"; echo "$out" | grep -iE "^Verified using|certificate SHA-256"
  echo "$out" | grep -qiE "certificate SHA-256 digest: $want" || { echo "::error::$f is not signed with the release key"; exit 1; }
  if [ "${ROTATED:-}" = "1" ]; then
    echo "$out" | grep -q "Verified using v3 scheme.*: true" || { echo "::error::$f has no valid v3 signature"; exit 1; }
    last=$(echo "$out" | grep -iE "certificate SHA-256 digest" | tail -1 | sed 's/.*digest: *//' | tr 'A-F' 'a-f')
    [ "$last" = "$want" ] || { echo "::error::$f: the release key is not the newest signer"; exit 1; }
  else
    if echo "$out" | grep -qi "Android Debug"; then echo "::error::$f is signed with the debug key"; exit 1; fi
  fi
done
