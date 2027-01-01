#!/bin/bash
set -euo pipefail
src="$RUNNER_TEMP/source"
git init -q "$src"
git -C "$src" fetch -q --depth=1 https://github.com/laogou717/dogsc.git refs/tags/v0.4.5
git -C "$src" checkout -q --detach FETCH_HEAD
test "$(git -C "$src" rev-parse HEAD)" = 648c2d704bb6df415c0b659544695da46e3e5189
test -z "$(git -C "$src" status --porcelain)"
git -C "$src" rev-parse HEAD > "$RUNNER_TEMP/evidence/source.txt"
