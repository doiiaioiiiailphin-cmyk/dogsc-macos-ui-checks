#!/bin/bash
# Each group runs on its own disposable Mac. Only user-interface events on
# the signed test application's own windows, using a fresh synthetic project.
set -euo pipefail
[[ "${GITHUB_ACTIONS:-}" == true && -n "$RUNNER_TEMP" ]]
case "$SCENE" in
  batch-port-five) scenes="vfive-title vfive-templates vfive-ink vfive-rotation crop video-layout" ;;
  batch-tags)
    # AppKit can reuse the first help-tag window indefinitely on a runner.
    # Use exactly one hovered control per app launch.
    scenes=""
    for i in $(seq 1 25); do
      jq --argjson i "$i" '[.[0], .[$i]]' steps/editor-help-tags.json >"steps/editor-help-$i.json"
      scenes="$scenes help-$i"
    done
    ;;
  batch-retry) scenes="zoom-retry freeze-retry title-retry segment-retry tips-retry" ;;
  batch-menus) scenes="tools tools-more presets export delivery hints" ;;
  batch-timeline) scenes="timeline-context timeline-context-more timeline-layer clip fold-group track-states attributes keys" ;;
  batch-library) scenes="library media-folders media-detail titles title-detail cues cue-sound caption-style" ;;
  batch-inspector) scenes="properties inspector pointer audio-options segment segment-more segment-frame programme" ;;
  batch-effects) scenes="pose perspective zoom shot-pace effect-coverage optics crop" ;;
  batch-media) scenes="camera-layout camera-more video-layout layer-detail motion-detail motion-inspector soundroom" ;;
  batch-opening) scenes="opening-options open-cards opening-legacy plates moving-backgrounds tour camera" ;;
  batch-layout) scenes="parameters details overview sizes gesture-smoke select-range" ;;
  batch-english) scenes="english properties-english" ;;
  *) exit 64 ;;
esac
export BATCH=1
bash upstream.sh
fail=0
for name in $scenes; do
  export SCENE="editor-$name"
  export FIXTURES="$RUNNER_TEMP/case-$name"
  [[ -f "steps/$SCENE.json" ]]
  bash fixtures/make-fixture.sh "$RUNNER_TEMP/source" "$FIXTURES"
  echo "::group::$name"
  if ! bash drive.sh; then fail=1; fi
  echo "::endgroup::"
  # Limit cleanup to the verified executable inside this runner's scratch directory.
  for pid in $(pgrep -x DogSC || true); do
    if [[ "$(ps -p "$pid" -o comm=)" == "$RUNNER_TEMP/DogSC.app/Contents/MacOS/DogSC" ]]; then
      kill "$pid" || true
    fi
  done
  sleep 1
  if pgrep -x DogSC >/dev/null; then echo "Test process still active"; exit 1; fi
  defaults delete cn.laogou.dogsc 2>/dev/null || true
done
test -z "$(git -C "$RUNNER_TEMP/source" status --porcelain)"
exit "$fail"
