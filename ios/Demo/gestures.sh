#!/bin/bash
# Runs the UI tests, real taps and swipes against the pretend PC, and keeps the pictures they take.
#   gestures.sh <simulator id> <output folder> [test class or class/method, comma separated]
set -uo pipefail
SIM=$1; mkdir -p "$2"; OUT=$(cd "$2" && pwd); HERE=$(cd "$(dirname "$0")" && pwd)
ONLY=()
IFS=',' read -ra NAMES <<< "${3:-}"
# The bash of macOS stops at an empty list, hence the odd expansion.
for name in ${NAMES[@]+"${NAMES[@]}"}; do ONLY+=("-only-testing:YNALabUITests/$name"); done
[[ ${#ONLY[@]} -eq 0 ]] && ONLY=(-only-testing:YNALabUITests)

python3 "$HERE/demo_pc.py" 8765 > "$OUT/demo-pc.log" 2>&1 &
PC=$!; trap 'kill $PC 2>/dev/null' EXIT
cd "$HERE/.." || exit 1
xcrun simctl bootstatus "$SIM" -b > /dev/null
xcrun simctl status_bar "$SIM" override --time 9:41 --batteryState charged --batteryLevel 100 --cellularBars 4 --wifiBars 3
for service in photos microphone; do xcrun simctl privacy "$SIM" grant $service com.ynalab.app; done
TEST_RUNNER_PICTURES="$OUT" xcodebuild test-without-building -project YNALab.xcodeproj -scheme YNALab -destination "id=$SIM" \
  -derivedDataPath build "${ONLY[@]}" 2>&1 | tee "$OUT/gestures.log" | xcbeautify --renderer github-actions --quiet
STATUS=${PIPESTATUS[0]}
grep -E 'error: |Fatal error|crashed|Executed [0-9]+ test' "$OUT/gestures.log" | sed "s#$PWD/##g" | sort -u > "$OUT/gestures.txt"
for f in "$OUT"/*.png; do [[ -f $f ]] && sips -s format jpeg -s formatOptions 82 "$f" --out "${f%.png}.jpg" > /dev/null && rm "$f"; done
exit "$STATUS"
