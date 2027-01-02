#!/bin/bash
set -euo pipefail
out="$RUNNER_TEMP/evidence"
"$RUNNER_TEMP/display" --hold 900 >"$out/display.json" &
display_pid=$!
trap 'kill "$display_pid" 2>/dev/null || true' EXIT
for i in {1..80}; do [[ -s "$out/display.json" ]] && break; sleep .1; done
cat "$out/display.json"
if [[ "$SCENE" == *-english ]]; then
  defaults write cn.laogou.dogsc AppleLanguages -array en
else
  defaults write cn.laogou.dogsc AppleLanguages -array zh-Hans
fi
defaults write cn.laogou.dogsc app.appearance -string "$THEME"
defaults write cn.laogou.dogsc SUEnableAutomaticChecks -bool false
app="$RUNNER_TEMP/DogSC.app"
if [[ "$SCENE" == opening || "$SCENE" == *-animation ]]; then
  bash motion.sh
fi
if [[ "$SCENE" == editor* ]]; then
  if [[ "$SCENE" == editor-library-flow ]]; then
    catalog="$RUNNER_TEMP/Catalog"
    mkdir -p "$catalog"
    for name in Alpha Beta; do
      ditto "$RUNNER_TEMP/fixtures/DogSC Fixture.dogscproject" "$catalog/$name.dogscproject"
    done
    defaults write cn.laogou.dogsc cn.laogou.dogsc.projects-folder -string "$catalog"
  fi
  open -n -a "$app" "${FIXTURES:-$RUNNER_TEMP/fixtures}/DogSC Fixture.dogscproject"
  sleep 7
else
  open -n "$app"
  if [[ "$SCENE" == welcome && -x "$RUNNER_TEMP/grab" ]]; then
    for i in {1..80}; do
      if pid=$(pgrep -x DogSC); then break; fi
      sleep .05
    done
    "$RUNNER_TEMP/grab" "$pid" "$out/opening" intro 80 54 68 || echo "Optional sequence unavailable"
  fi
  if [[ "$SCENE" == opening ]]; then sleep 11; else sleep 6; fi
fi
if [[ "$SCENE" == opening ]]; then
  pid=$(pgrep -x DogSC)
  if [[ -x "$RUNNER_TEMP/clip" ]]; then
    "$RUNNER_TEMP/clip" "$pid" "$out/animation" "$THEME" replay 3900 11000 60 &
    clip_pid=$!
    for i in {1..310}; do
      if [[ -s "$out/animation/$THEME.ready" ]] || ! kill -0 "$clip_pid" 2>/dev/null; then break; fi
      sleep .05
    done
    if [[ ! -s "$out/animation/$THEME.ready" ]]; then wait "$clip_pid" || true; exit 1; fi
  else
    exit 1
  fi
fi
"$RUNNER_TEMP/walk" "$out/$SCENE" "steps/$SCENE.json"
if [[ "$SCENE" == editor-return-animation ]]; then
  xcrun swiftc -swift-version 5 -parse-as-library -O -target arm64-apple-macosx14.2 capture/InspectorStream.swift -o "$RUNNER_TEMP/observe"
  mkdir "$out/return"
  "$RUNNER_TEMP/observe" "$out/return" &
  observer=$!
  for i in {1..120}; do
    if [[ -s "$out/return/ready" ]] || ! kill -0 "$observer" 2>/dev/null; then break; fi
    sleep .1
  done
  "$RUNNER_TEMP/walk" "$out/return" capture/return.json
  touch "$out/return/done"
  wait "$observer"
fi
if [[ -n "${clip_pid:-}" ]]; then wait "$clip_pid"; fi
codesign --verify --deep --strict "$app"
