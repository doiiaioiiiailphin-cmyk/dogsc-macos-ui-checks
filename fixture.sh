#!/bin/bash
set -euo pipefail
src="$RUNNER_TEMP/source"
git init -q "$src"
git -C "$src" fetch -q --depth=1 https://github.com/laogou717/dogsc.git refs/tags/v0.4.4
git -C "$src" checkout -q --detach FETCH_HEAD
test "$(git -C "$src" rev-parse HEAD)" = 81b45fb3f5818812ffa73ea0c754b34aabda4469
bash fixtures/make-fixture.sh "$src" "$RUNNER_TEMP/fixtures"
test -z "$(git -C "$src" status --porcelain)"
git -C "$src" rev-parse HEAD > "$RUNNER_TEMP/evidence/source.txt"
if [[ "$SCENE" == editor-sizes ]]; then
  # Only the deterministic calibration signal (stock logo, synthetic noise).
  # Generated on this disposable runner, never copied from a workstation.
  clip="$RUNNER_TEMP/fixtures/DogSC Fixture.dogscproject/media/screen-0001.mp4"
  cmp "$RUNNER_TEMP/fixtures/DogSC Fixture.mp4" "$clip"
  cp "$clip" "$RUNNER_TEMP/evidence/screen-0001.mp4"
  (cd "$RUNNER_TEMP/evidence" && shasum -a 256 screen-0001.mp4 > calibration.sha256)
fi
