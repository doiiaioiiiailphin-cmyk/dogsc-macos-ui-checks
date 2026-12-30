#!/bin/bash
set -euo pipefail
: "${RUNNER_TEMP:?Use an isolated runner}"
cd "$RUNNER_TEMP"
curl --proto '=https' --proto-redir '=https' --fail --silent --show-error --location --retry 3 \
  'https://github.com/laogou717/dogsc/releases/download/v0.4.4/DogSC-v0.4.4-macOS.dmg' -o DogSC.dmg
echo '1dd0fbd50ae1e6b066319f585468f393f264666aff246bd8b3aa6aaa85fb31e1  DogSC.dmg' | shasum -a 256 -c -
mkdir -p volume evidence
hdiutil attach -readonly -nobrowse -mountpoint "$RUNNER_TEMP/volume" DogSC.dmg
trap 'hdiutil detach "$RUNNER_TEMP/volume"' EXIT
ditto volume/DogSC.app DogSC.app
codesign --verify --deep --strict DogSC.app
info=DogSC.app/Contents/Info.plist
test "$(plutil -extract CFBundleIdentifier raw "$info")" = cn.laogou.dogsc
test "$(plutil -extract CFBundleVersion raw "$info")" = 29
test "$(plutil -extract CFBundleShortVersionString raw "$info")" = 0.4.4
{
  sw_vers
  uname -m
  shasum -a 256 DogSC.dmg DogSC.app/Contents/MacOS/DogSC
  for key in CFBundleIdentifier CFBundleVersion CFBundleShortVersionString; do
    plutil -extract "$key" raw "$info"
  done
} | tee evidence/build.txt
