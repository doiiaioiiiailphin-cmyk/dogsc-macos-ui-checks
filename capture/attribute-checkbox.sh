#!/usr/bin/env bash
# Usage: bash capture/attribute-checkbox.sh DOGSC_CHECKOUT EMPTY_OUTPUT
# Keep the same launcher signature as the other captures. No checkout files are read.
set -euo pipefail
[[ $# == 2 && -n "$2" ]] || exit 2
here="$(cd "$(dirname "$0")" && pwd -P)"
mkdir -p "$2"
out="$(cd "$2" && pwd -P)"
[[ -z "$(ls -A "$out")" ]] || { echo "Empty output directory required" >&2; exit 2; }
work="$(mktemp -d)"
trap 'rm -f "$work/checkbox"; rmdir "$work"' EXIT
xcrun swiftc -swift-version 5 -target "$(uname -m)-apple-macosx14.0" -parse-as-library -O -framework AppKit -framework SwiftUI \
  "$here/AttributeCheckbox.swift" -o "$work/checkbox"
bash "$here/foreground.sh" "$work/checkbox" "$out"
test -s "$out/checkbox.json"

