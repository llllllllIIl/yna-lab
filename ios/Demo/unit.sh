#!/bin/bash
# Runs the unit tests.
#   unit.sh <simulator id> <output folder>
set -uo pipefail
SIM=$1; mkdir -p "$2"; OUT=$(cd "$2" && pwd); cd "$(dirname "$0")/.." || exit 1
xcodebuild test-without-building -project YNALab.xcodeproj -scheme YNALab -destination "id=$SIM" -derivedDataPath build \
  -only-testing:YNALabTests 2>&1 | tee "$OUT/unit.log" | xcbeautify --renderer github-actions --quiet
STATUS=${PIPESTATUS[0]}
grep -E 'error: |Fatal error|crashed|Executed [0-9]+ test' "$OUT/unit.log" | sed "s#$PWD/##g" | sort -u > "$OUT/unit.txt"
exit "$STATUS"
