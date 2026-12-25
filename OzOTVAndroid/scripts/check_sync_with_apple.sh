#!/bin/bash
# Swaps sync messages between the Android code and the real iPhone/Apple TV code. Needs a Mac with Xcode.
set -euo pipefail
cd "$(dirname "$0")/../.."
work=$(mktemp -d "${TMPDIR:-/tmp}/ozotv-sync.XXXXXXXX")
trap 'rm -rf "$work"' EXIT

xcrun swiftc -parse-as-library OzOTV/{Library,ExtendedFeatures,OzOTV2Engine,Localization}.swift \
    OzOTVAndroid/scripts/SyncInterop.swift -o "$work/interop" -lz 2>&1 | grep -E "error" || true
"$work/interop" write OzOTVAndroid/app/src/test/resources/apple_sync_bundle.bin
(cd OzOTVAndroid && OZOTV_SYNC_OUT="$work/android.bin" ./gradlew testDebugUnitTest --rerun --tests '*SyncBundleTest*' --console=plain -q)
"$work/interop" read "$work/android.bin"
