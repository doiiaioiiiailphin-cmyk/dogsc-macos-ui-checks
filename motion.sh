#!/bin/bash
# Visual preference on a disposable hosted test VM only.
set -euo pipefail
[[ "$GITHUB_ACTIONS" == true && "$RUNNER_OS" == macOS ]]
out="$RUNNER_TEMP/evidence"
cat > "$RUNNER_TEMP/MotionCheck.swift" <<'SWIFT'
import AppKit
let state = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
print(state ? "reduced" : "full")
SWIFT
xcrun swiftc "$RUNNER_TEMP/MotionCheck.swift" -o "$RUNNER_TEMP/motion"
"$RUNNER_TEMP/motion" | tee "$out/motion-before.txt"
if [[ "$(cat "$out/motion-before.txt")" == reduced ]]; then
    defaults write com.apple.universalaccess reduceMotion -bool false || echo "Preference unavailable"
    sleep 1
fi
"$RUNNER_TEMP/motion" | tee "$out/motion-after.txt"
