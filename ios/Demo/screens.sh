#!/bin/bash
# Opens the app in every state listed in screens.txt and takes a picture of each one.
#   screens.sh <simulator id> <output folder> [only names matching this pattern]
# The app talks to demo_pc.py, a pretend PC with made-up data.
set -uo pipefail
SIM=$1; mkdir -p "$2"; OUT=$(cd "$2" && pwd); ONLY=${3:-.}
HERE=$(cd "$(dirname "$0")" && pwd); APP=$HERE/../build/Build/Products/Debug-iphonesimulator/YNALab.app; ID=com.ynalab.app; BAD=0

python3 "$HERE/demo_pc.py" 8765 > "$OUT/../demo-pc.log" 2>&1 &
PC=$!; trap 'kill $PC 2>/dev/null' EXIT

xcrun simctl bootstatus "$SIM" -b > /dev/null
xcrun simctl status_bar "$SIM" override --time 9:41 --batteryState charged --batteryLevel 100 --cellularBars 4 --wifiBars 3
xcrun simctl install "$SIM" "$APP" || exit 1
xcrun simctl addmedia "$SIM" "$HERE"/media/photos/* || echo "::warning::the sample photos were not added"
for service in photos microphone; do xcrun simctl privacy "$SIM" grant $service $ID; done

while IFS='|' read -r name wait args; do
  name=$(echo $name); [[ -z $name || $name == \#* ]] && continue
  [[ $name =~ $ONLY ]] || continue
  # shellcheck disable=SC2086
  pid=$(xcrun simctl launch --terminate-running-process "$SIM" $ID -demo YES -AppleLanguages "(it)" -AppleLocale it_IT $args | sed -n 's/.*: //p')
  sleep "$wait"
  # An app in the simulator is an ordinary process of the Mac.
  if [[ -z $pid ]] || ! kill -0 "$pid" 2> /dev/null; then echo "::error::the app is not running in the state $name"; BAD=1; fi
  xcrun simctl io "$SIM" screenshot --type=png "$OUT/$name.png" > /dev/null 2>&1 || { echo "::warning::no picture of $name"; BAD=1; }
done < "$HERE/screens.txt"

for f in "$OUT"/*.png; do sips -s format jpeg -s formatOptions 82 "$f" --out "${f%.png}.jpg" > /dev/null && rm "$f"; done
find ~/Library/Logs/DiagnosticReports -name 'YNALab*' -newer "$OUT/../demo-pc.log" -exec cp {} "$OUT/.." \; 2> /dev/null
exit $BAD
