#!/bin/bash
# Boots a simulator and builds the app and its tests for it.
#   build.sh <device type, for example iPhone-17-Pro> <output folder>
# Leaves the simulator's id in $SIM for the next steps, and errors and warnings in problems.txt.
set -uo pipefail
TYPE=$1; mkdir -p "$2"; OUT=$(cd "$2" && pwd); cd "$(dirname "$0")/.." || exit 1
sudo xcode-select -s "${XCODE:-/Applications/Xcode_26.3.app}"
SIM=$(xcrun simctl create "YNA $TYPE" "com.apple.CoreSimulator.SimDeviceType.$TYPE" com.apple.CoreSimulator.SimRuntime.iOS-26-2)
echo "SIM=$SIM" >> "${GITHUB_ENV:-/dev/null}"
xcrun simctl boot "$SIM" &

for _ in 1 2 3; do
  command -v xcodegen > /dev/null && break
  HOMEBREW_NO_AUTO_UPDATE=1 brew install --quiet xcodegen
done
xcodegen generate --quiet || exit 1

xcodebuild build-for-testing -project YNALab.xcodeproj -scheme YNALab -destination "id=$SIM" -derivedDataPath build \
  CODE_SIGNING_ALLOWED=NO 2>&1 | tee "$OUT/build.log" | xcbeautify --renderer github-actions --quiet
STATUS=${PIPESTATUS[0]}
grep -E '(error|warning): ' "$OUT/build.log" | sed "s#$PWD/##g" | sort -u > "$OUT/problems.txt"
exit "$STATUS"
