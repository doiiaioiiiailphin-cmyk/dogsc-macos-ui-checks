#!/usr/bin/env bash
# Usage: bash capture/small-button.sh DOGSC_CHECKOUT EMPTY_OUTPUT
# A public-SDK-only probe; the checkout parameter is intentionally unused.
set -euo pipefail
[[ $# == 2 && -n "$2" ]] || exit 2
here="$(cd "$(dirname "$0")" && pwd -P)"
mkdir -p "$2"
out="$(cd "$2" && pwd -P)"
[[ -z "$(ls -A "$out")" ]] || { echo "Empty output directory required" >&2; exit 2; }
work="$(mktemp -d)"
trap 'rm -f "$work/small"; rmdir "$work"' EXIT
xcrun swiftc -swift-version 5 -target "$(uname -m)-apple-macosx14.0" -parse-as-library -O -framework AppKit -framework SwiftUI -framework CoreText \
  "$here/SmallButtonViews.swift" -o "$work/small"
bash "$here/foreground.sh" "$work/small" "$out"
test -s "$out/buttons.json"

