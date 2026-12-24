#!/usr/bin/env bash
# Fails if an APK lacks lib/<abi>/libserene_api.so for its CPU type.
# arm64 -> arm64-v8a, armv7 -> armeabi-v7a, x86_64 -> x86_64, universal -> both of those.
# Usage: bash scripts/check-apk-core.sh dist/*.apk
set -u
fail=0
for apk in "$@"; do
  case "$apk" in
    *arm64*) abis="arm64-v8a" ;;
    *armv7*) abis="armeabi-v7a" ;;
    *x86_64*) abis="x86_64" ;;
    *universal*) abis="arm64-v8a armeabi-v7a" ;;
    *) echo "skip (unknown type): $apk"; continue ;;
  esac
  listing=$(unzip -l "$apk")
  for abi in $abis; do
    if echo "$listing" | grep -q "lib/$abi/libserene_api.so"; then
      echo "ok   $(basename "$apk"): lib/$abi/libserene_api.so"
    else
      echo "::error::$(basename "$apk") is missing lib/$abi/libserene_api.so"
      fail=1
    fi
  done
done
exit $fail
