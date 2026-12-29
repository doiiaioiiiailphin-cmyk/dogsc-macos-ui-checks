#!/bin/bash
set -euo pipefail
src="$RUNNER_TEMP/source"
git init -q "$src"
git -C "$src" fetch -q --depth=1 https://github.com/laogou717/dogsc.git refs/tags/v0.4.3
git -C "$src" checkout -q --detach FETCH_HEAD
test "$(git -C "$src" rev-parse HEAD)" = f57b46968b81fbf4bed287fe6e5ee68eb65639bc
bash fixtures/make-fixture.sh "$src" "$RUNNER_TEMP/fixtures"
test -z "$(git -C "$src" status --porcelain)"
git -C "$src" rev-parse HEAD > "$RUNNER_TEMP/evidence/source.txt"
