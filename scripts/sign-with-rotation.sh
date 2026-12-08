#!/usr/bin/env bash
# Re-signs APKs so phones that have Serene signed with the OLD key (the debug key)
# can still update to a build signed with the NEW release key (APK Signature
# Scheme v3 key rotation, a "proof-of-rotation" lineage).
#
# Usage: scripts/sign-with-rotation.sh app1.apk [app2.apk ...]   (signs in place)
#
# Needed environment (passwords are read from the environment, never from the
# command line, so they do not show in logs or process lists):
#   NEW_KS NEW_KS_PASS NEW_KEY_ALIAS NEW_KEY_PASS    the release key
#   OLD_KS OLD_KS_PASS OLD_KEY_ALIAS OLD_KEY_PASS    the old (debug) key
#   APKSIGNER         optional: path to apksigner (default: newest in the Android SDK)
#   LINEAGE           optional: where to write the lineage file
#   ROTATION_MIN_SDK  optional: first Android version that uses the new key (default 28)
set -euo pipefail

[ "$#" -ge 1 ] || { echo "usage: $0 file.apk [more.apk ...]" >&2; exit 2; }
for v in NEW_KS NEW_KS_PASS NEW_KEY_ALIAS NEW_KEY_PASS OLD_KS OLD_KS_PASS OLD_KEY_ALIAS OLD_KEY_PASS; do
  [ -n "${!v:-}" ] || { echo "::error::$v is not set" >&2; exit 2; }
done

if [ -z "${APKSIGNER:-}" ]; then
  sdk="${ANDROID_HOME:-${ANDROID_SDK_ROOT:-${LOCALAPPDATA:-}/Android/Sdk}}"
  command -v cygpath >/dev/null 2>&1 && sdk=$(cygpath -u "$sdk")
  APKSIGNER=$(ls -d "$sdk"/build-tools/*/apksigner{,.bat} 2>/dev/null | sort -V | tail -1 || true)
  [ -n "$APKSIGNER" ] || { echo "::error::apksigner not found (set APKSIGNER)" >&2; exit 2; }
fi
LINEAGE="${LINEAGE:-$(mktemp -d)/serene.lineage}"
MIN="${ROTATION_MIN_SDK:-28}"

"$APKSIGNER" rotate --out "$LINEAGE" \
  --old-signer --ks "$OLD_KS" --ks-pass env:OLD_KS_PASS --ks-key-alias "$OLD_KEY_ALIAS" --key-pass env:OLD_KEY_PASS \
  --new-signer --ks "$NEW_KS" --ks-pass env:NEW_KS_PASS --ks-key-alias "$NEW_KEY_ALIAS" --key-pass env:NEW_KEY_PASS

for apk in "$@"; do
  echo "Re-signing $apk"
  "$APKSIGNER" sign \
    --ks "$OLD_KS" --ks-pass env:OLD_KS_PASS --ks-key-alias "$OLD_KEY_ALIAS" --key-pass env:OLD_KEY_PASS \
    --next-signer \
    --ks "$NEW_KS" --ks-pass env:NEW_KS_PASS --ks-key-alias "$NEW_KEY_ALIAS" --key-pass env:NEW_KEY_PASS \
    --lineage "$LINEAGE" \
    --rotation-min-sdk-version "$MIN" \
    --v4-signing-enabled false \
    "$apk"
done
echo "$LINEAGE"
