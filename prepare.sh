#!/bin/bash
set -euo pipefail
: "${RUNNER_TEMP:?Use an isolated runner}"
cd "$RUNNER_TEMP"
curl --proto '=https' --proto-redir '=https' --fail --silent --show-error --location --retry 3 \
  'https://github.com/laogou717/dogsc/releases/download/v0.4.3/DogSC-v0.4.3-macOS.dmg' -o DogSC.dmg
echo '7638e517bbc7dbf2b45d9a746f72b8946582b60d9e40c0f63004259a1525af10  DogSC.dmg' | shasum -a 256 -c -
mkdir -p volume evidence
hdiutil attach -readonly -nobrowse -mountpoint "$RUNNER_TEMP/volume" DogSC.dmg
trap 'hdiutil detach "$RUNNER_TEMP/volume"' EXIT
ditto volume/DogSC.app DogSC.app
codesign --verify --deep --strict DogSC.app
info=DogSC.app/Contents/Info.plist
test "$(plutil -extract CFBundleIdentifier raw "$info")" = cn.laogou.dogsc
test "$(plutil -extract CFBundleVersion raw "$info")" = 28
test "$(plutil -extract CFBundleShortVersionString raw "$info")" = 0.4.3
{
  sw_vers
  uname -m
  shasum -a 256 DogSC.dmg DogSC.app/Contents/MacOS/DogSC
  for key in CFBundleIdentifier CFBundleVersion CFBundleShortVersionString; do
    plutil -extract "$key" raw "$info"
  done
} | tee evidence/build.txt
