#!/bin/bash
# Compiles the app for a real iPhone too: the simulator's build never sees what sits behind #if !targetEnvironment(simulator).
#   device.sh <output folder>
set -uo pipefail
mkdir -p "$1"; OUT=$(cd "$1" && pwd); cd "$(dirname "$0")/.." || exit 1
xcodebuild build -project YNALab.xcodeproj -scheme YNALab -destination 'generic/platform=iOS' -derivedDataPath build-device \
  CODE_SIGNING_ALLOWED=NO 2>&1 | tee "$OUT/device.log" | xcbeautify --renderer github-actions --quiet
STATUS=${PIPESTATUS[0]}
grep -E '(error|warning): ' "$OUT/device.log" | sed "s#$PWD/##g" | sort -u >> "$OUT/problems.txt"
exit "$STATUS"
