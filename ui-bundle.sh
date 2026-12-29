#!/bin/bash
# Run a stand-alone test host using the unmodified package's test plugin.
set -euo pipefail
pkg="$RUNNER_TEMP/package"
platform="$(xcrun --sdk macosx --show-sdk-platform-path)"
frameworks="$platform/Developer/Library/Frameworks"
extra="$platform/Developer/usr/lib"
host="$RUNNER_TEMP/DogSCUIQA.app"
bin="$host/Contents/MacOS"
resources="$host/Contents/Resources"
mkdir -p "$bin" "$resources"
cp -R "$pkg/Resources/zh-Hans.lproj" "$pkg/Resources/en.lproj" "$resources/"
diff -qr "$pkg/Resources/zh-Hans.lproj" "$resources/zh-Hans.lproj"
diff -qr "$pkg/Resources/en.lproj" "$resources/en.lproj"
cat > "$host/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>org.ui-checks.local-host</string>
<key>CFBundleName</key><string>DogSCUIQA</string>
<key>CFBundleExecutable</key><string>DogSCUIQA</string>
<key>CFBundleDevelopmentRegion</key><string>en</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleVersion</key><string>1</string>
</dict></plist>
PLIST
xcrun swiftc -swift-version 5 -F "$frameworks" -L "$extra" -framework XCTest \
  -Xlinker -rpath -Xlinker "$frameworks" -Xlinker -rpath -Xlinker "$extra" \
  capture/UITestHost.swift -o "$bin/DogSCUIQA"
find "$pkg/.build" -type d -name '*.xctest' -print > "$RUNNER_TEMP/bundles.txt"
cat "$RUNNER_TEMP/bundles.txt"
testbundle="$(awk '/\/DogSCAppTests\.xctest$/ {print;exit}' "$RUNNER_TEMP/bundles.txt")"
if [[ -z "$testbundle" ]]; then
  testbundle="$(awk '/PackageTests\.xctest$/ {print;exit}' "$RUNNER_TEMP/bundles.txt")"
fi
if [[ -z "$testbundle" || ! -d "$testbundle" ]]; then
  echo "Missing DogSCAppTests.xctest" >&2
  exit 70
fi
echo "Running localized $CASE via $testbundle"
"$bin/DogSCUIQA" "$testbundle" "$CASE" || {
  code=$?
  echo "Localized host returned $code" >&2
  exit "$code"
}
