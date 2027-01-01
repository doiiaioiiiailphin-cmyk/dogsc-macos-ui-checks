#!/usr/bin/env bash
# Offline generator. Usage: bash make-fixture.sh /path/to/dogsc /path/to/empty/output
set -euo pipefail
[[ $# -eq 2 ]] || { echo "Usage: bash make-fixture.sh DOGSC_CHECKOUT OUTPUT_DIR" >&2; exit 2; }
[[ "$(uname -s)" == Darwin ]] || { echo "AVFoundation requires macOS." >&2; exit 2; }
here="$(cd "$(dirname "$0")" && pwd -P)"
src="$(cd "$1" && pwd -P)"
[[ -d "$src/Sources/RecorderCore" && -f "$src/Resources/AppIconMaster.png" && -f "$here/Fixture.swift" ]] ||
    { echo "Expected unmodified DogSC v0.4.4 sources, icon and Fixture.swift" >&2; exit 2; }
mkdir -p "$2"
out="$(cd "$2" && pwd -P)"
for ext in dogscproject mp4 srt; do
    target="$out/DogSC Fixture.$ext"
    [[ ! -e "$target" && ! -L "$target" ]] || { echo "Already exists: $target" >&2; exit 2; }
done
tmp="$(mktemp -d "$out/.fixture.XXXXXXXX")"
cleanup() {
    case "$tmp" in "$out"/.fixture.????????) rm -rf -- "$tmp" ;; esac
}
trap cleanup EXIT
target="$(uname -m)-apple-macosx14.0"
# Compile the original model as a separate local module. This does not touch
# Package.swift, .build or the app, and does not resolve SwiftPM packages.
if [[ "${BATCH:-}" == 1 && -x "$RUNNER_TEMP/fixture-bin" ]]; then
    cp "$RUNNER_TEMP/fixture-bin" "$tmp/fixture"
else
xcrun swiftc -target "$target" -swift-version 6 -package-name DogSC -parse-as-library \
    -module-name RecorderCore -emit-library -static -emit-module \
    -emit-module-path "$tmp/RecorderCore.swiftmodule" -o "$tmp/libRecorderCore.a" \
    "$src"/Sources/RecorderCore/*.swift
xcrun swiftc -target "$target" -swift-version 5 -parse-as-library \
    -I "$tmp" -L "$tmp" -lRecorderCore "$here/Fixture.swift" -o "$tmp/fixture"
if [[ "${BATCH:-}" == 1 ]]; then cp "$tmp/fixture" "$RUNNER_TEMP/fixture-bin"; fi
fi
if [[ "${SCENE:-}" == editor-layer-detail || "${SCENE:-}" == editor-exposed-sticker ]]; then
    DOGSC_STICKER_FIXTURE=1 "$tmp/fixture" "$src/Resources/AppIconMaster.png" "$tmp"
elif [[ "${SCENE:-}" == editor-motion-detail || "${SCENE:-}" == editor-motion-inspector ]]; then
    DOGSC_MOTION_FIXTURE=1 "$tmp/fixture" "$src/Resources/AppIconMaster.png" "$tmp"
elif [[ "${SCENE:-}" == editor-opening-legacy ]]; then
    DOGSC_STICKER_FIXTURE=1 DOGSC_CAMERA_FIXTURE=1 DOGSC_LEGACY_FIXTURE=1 "$tmp/fixture" "$src/Resources/AppIconMaster.png" "$tmp"
elif [[ "${SCENE:-}" == editor-video-layout ]]; then
    DOGSC_CAMERA_FIXTURE=1 DOGSC_VIDEO_FIXTURE=1 "$tmp/fixture" "$src/Resources/AppIconMaster.png" "$tmp"
elif [[ "${SCENE:-}" == editor-keys ]]; then
    DOGSC_KEYS_FIXTURE=1 "$tmp/fixture" "$src/Resources/AppIconMaster.png" "$tmp"
elif [[ "${SCENE:-}" == editor-camera-layout || "${SCENE:-}" == editor-camera-more ]]; then
    DOGSC_CAMERA_FIXTURE=1 "$tmp/fixture" "$src/Resources/AppIconMaster.png" "$tmp"
else
    "$tmp/fixture" "$src/Resources/AppIconMaster.png" "$tmp"
fi
for ext in mp4 srt dogscproject; do
    mv -n "$tmp/DogSC Fixture.$ext" "$out/"
done
printf '%s\n' "$out/DogSC Fixture.dogscproject"

