#!/bin/bash
set -euo pipefail
src="$RUNNER_TEMP/source"
git init -q "$src"
git -C "$src" fetch -q --depth=1 https://github.com/laogou717/dogsc.git refs/tags/v0.4.4
git -C "$src" checkout -q --detach FETCH_HEAD
test "$(git -C "$src" rev-parse HEAD)" = 81b45fb3f5818812ffa73ea0c754b34aabda4469
test -z "$(git -C "$src" status --porcelain)"
git -C "$src" rev-parse HEAD > "$RUNNER_TEMP/evidence/source.txt"
