#!/bin/bash
set -euo pipefail
out="$RUNNER_TEMP/evidence"
"$RUNNER_TEMP/display" --hold 900 >"$out/display.json" &
display_pid=$!
trap 'kill "$display_pid" 2>/dev/null || true' EXIT
for i in {1..80}; do [[ -s "$out/display.json" ]] && break; sleep .1; done
cat "$out/display.json"
defaults write cn.laogou.dogsc AppleLanguages -array zh-Hans
defaults write cn.laogou.dogsc app.appearance -string "$THEME"
defaults write cn.laogou.dogsc SUEnableAutomaticChecks -bool false
app="$RUNNER_TEMP/DogSC.app"
if [[ "$SCENE" == opening || "$SCENE" == *-animation ]]; then
  bash motion.sh
fi
if [[ "$SCENE" == editor* ]]; then
  open -n -a "$app" "$RUNNER_TEMP/fixtures/DogSC Fixture.dogscproject"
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
  sleep 6
fi
if [[ "$SCENE" == opening ]]; then
  pid=$(pgrep -x DogSC)
  if [[ -x "$RUNNER_TEMP/clip" ]]; then
    "$RUNNER_TEMP/clip" "$pid" "$out/animation" "$THEME" intro 3900 8500 60 &
    clip_pid=$!
    for i in {1..150}; do
      if [[ -s "$out/animation/$THEME.ready" ]] || ! kill -0 "$clip_pid" 2>/dev/null; then break; fi
      sleep .05
    done
  fi
  if [[ -x "$RUNNER_TEMP/grab" ]]; then
    "$RUNNER_TEMP/grab" "$pid" "$out/keyframes" relaunch 180 18 200 &
    sample_pid=$!
  fi
fi
"$RUNNER_TEMP/walk" "$out/$SCENE" "steps/$SCENE.json"
if [[ -n "${clip_pid:-}" ]]; then wait "$clip_pid" || echo "No alpha clip"; fi
if [[ -n "${sample_pid:-}" ]]; then wait "$sample_pid" || echo "No sample"; fi
codesign --verify --deep --strict "$app"
