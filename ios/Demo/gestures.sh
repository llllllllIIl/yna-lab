#!/bin/bash
# Runs the UI tests (real taps and swipes) and keeps the pictures they take.
#   gestures.sh <simulator id> <output folder>
set -uo pipefail
SIM=$1; mkdir -p "$2"; OUT=$(cd "$2" && pwd); HERE=$(cd "$(dirname "$0")" && pwd)
python3 "$HERE/demo_pc.py" 8765 > "$OUT/demo-pc.log" 2>&1 &
PC=$!; trap 'kill $PC 2>/dev/null' EXIT
cd "$HERE/.."
TEST_RUNNER_PICTURES="$OUT" xcodebuild test-without-building -project YNALab.xcodeproj -scheme YNALab -destination "id=$SIM" \
  -derivedDataPath build -only-testing:YNALabUITests -resultBundlePath "$OUT/gestures.xcresult" | xcbeautify --renderer github-actions --quiet
