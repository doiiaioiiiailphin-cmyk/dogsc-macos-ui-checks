#!/bin/bash
set -euo pipefail
: "${RUNNER_TEMP:?Use an isolated runner}"
cd "$RUNNER_TEMP"
curl --proto '=https' --proto-redir '=https' --fail --silent --show-error --location --retry 3 \
  'https://github.com/laogou717/dogsc/releases/download/v0.4.5/DogSC-v0.4.5-macOS.dmg' -o DogSC.dmg
echo 'e1bcf5da106c085c09603c6aaf8a8ebb9d925cfde6cc51e32ee3b4c41e4531d5  DogSC.dmg' | shasum -a 256 -c -
mkdir -p volume evidence
hdiutil attach -readonly -nobrowse -mountpoint "$RUNNER_TEMP/volume" DogSC.dmg
trap 'hdiutil detach "$RUNNER_TEMP/volume"' EXIT
ditto volume/DogSC.app DogSC.app
codesign --verify --deep --strict DogSC.app
info=DogSC.app/Contents/Info.plist
test "$(plutil -extract CFBundleIdentifier raw "$info")" = cn.laogou.dogsc
test "$(plutil -extract CFBundleVersion raw "$info")" = 30
test "$(plutil -extract CFBundleShortVersionString raw "$info")" = 0.4.5
{
  sw_vers
  uname -m
  shasum -a 256 DogSC.dmg DogSC.app/Contents/MacOS/DogSC
  for key in CFBundleIdentifier CFBundleVersion CFBundleShortVersionString; do
    plutil -extract "$key" raw "$info"
  done
} | tee evidence/build.txt
