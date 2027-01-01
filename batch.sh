#!/bin/bash
# Each group runs on its own disposable Mac. Only user-interface events on
# the signed test application's own windows, using a fresh synthetic project.
set -euo pipefail
[[ "${GITHUB_ACTIONS:-}" == true && -n "$RUNNER_TEMP" ]]
if [[ "$SCENE" == batch-detail-* ]]; then
  export DEEP=1
  SCENE="batch-${SCENE#batch-detail-}"
fi
if [[ "$SCENE" == batch-popup-* ]]; then export POPUPS=1; fi
if [[ "$SCENE" == batch-wide-* ]]; then export WIDE=1; fi
case "$SCENE" in
  batch-wide-bounds) scenes="settings-more library-flow" ;;
  batch-wide-fields) scenes="tools-more title-detail title-retry media-detail media-folders" ;;
  batch-wide-ruler) scenes="timeline-layer track-states overview cue-select" ;;
  batch-wide-exposed) scenes="exposed-sticker exposed-folders exposed-programme" ;;
  batch-wide-group) scenes="mixed-pickers" ;;
  batch-wide-last)
    scenes="library-scroll verify focus-choices metadata-focus"
    if [[ "$THEME" == light ]]; then scenes="$scenes camera-more motion-inspector"; fi ;;
  batch-wide-sheets) scenes="library-scroll settings library-folders" ;;
  batch-wide-lens) scenes="optics effect-coverage shot-pace pose perspective zoom zoom-back zoom-retry" ;;
  batch-wide-layout) scenes="plates metadata-focus moving-backgrounds details parameters properties properties-english pointer" ;;
  batch-wide-scenes) scenes="segment segment-frame segment-more segment-retry freeze-retry focus-choices scope-edges" ;;
  batch-wide-content) scenes="opening-options opening-legacy open-cards audio-options cue-sound cues caption-style search-controls" ;;
  batch-wide-tracks) scenes="camera-more keys motion-inspector timeline-context timeline-context-more fold-group video-layout layer-detail" ;;
  batch-popup-library) scenes="library-actions library-folders library-measure library-badges library-flow" ;;
  batch-popup-state) scenes="welcome settings settings-more quality-compact focus-choices scope-pair export-alternate" ;;
  batch-popup-studio) scenes="tools tools-more delivery export presets" ;;
  batch-popup-track) scenes="attributes timeline-context timeline-context-more timeline-layer track-states fold-group clip select-range" ;;
  batch-popup-style) scenes="search-controls camera-layout layer-detail motion-detail caption-style title-detail titles cues title-retry" ;;
  batch-popup-edit) scenes="scope-edges crop keys audio-options programme segment-frame ratio-tag" ;;
  batch-popup-side) scenes="library media-detail media-folders tour english" ;;
  batch-compact) scenes="quality-compact metadata-focus" ;;
  batch-variants) scenes="scope-pair scope-edges ratio-tag export-alternate cue-select zoom-back" ;;
  batch-focus) scenes="library-badges focus-rail focus-choices scope-pair export-alternate" ;;
  batch-chrome) scenes="welcome recorder settings settings-more settings-ai" ;;
  batch-projects) scenes="library-actions library-folders library-measure library-flow" ;;
  batch-sound) scenes="programme audio-options soundroom keys cue-sound" ;;
  batch-clips) scenes="segment segment-more segment-frame segment-retry freeze-retry" ;;
  batch-pictures) scenes="camera-layout camera-more video-layout layer-detail" ;;
  batch-writing) scenes="titles title-detail title-retry cues caption-style" ;;
  batch-scenes) scenes="inspector properties pointer crop" ;;
  batch-stage) scenes="opening-options open-cards opening-legacy plates moving-backgrounds" ;;
  batch-tracks) scenes="timeline-context timeline-context-more timeline-layer track-states" ;;
  batch-grouping) scenes="attributes select-range clip fold-group" ;;
  batch-actions) scenes="tools tools-more presets export delivery" ;;
  batch-shelf) scenes="library media-folders media-detail tour" ;;
  batch-motion) scenes="motion-detail motion-inspector pose perspective" ;;
  batch-lens) scenes="zoom shot-pace effect-coverage optics zoom-retry" ;;
  batch-scale) scenes="parameters details overview sizes gesture-smoke search-controls" ;;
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
  case "$name" in
    welcome|recorder|settings|settings-more|settings-ai|library-badges|library-actions|library-folders|library-measure|library-scroll)
      export SCENE="$name" ;;
  esac
  export FIXTURES="$RUNNER_TEMP/case-$name"
  [[ -f "steps/$SCENE.json" ]]
  if [[ "$SCENE" == editor-* ]]; then
    bash fixtures/make-fixture.sh "$RUNNER_TEMP/source" "$FIXTURES"
  fi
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
