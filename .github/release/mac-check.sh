#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/../../out"
hdiutil attach -quiet -nobrowse -mountpoint "$RUNNER_TEMP/disk" Potoo.dmg
ditto "$RUNNER_TEMP/disk/Potoo.app" "$RUNNER_TEMP/Potoo.app"
hdiutil detach -quiet "$RUNNER_TEMP/disk"
app=$RUNNER_TEMP/Potoo.app
codesign --verify --deep --strict "$app"
codesign --display --verbose=2 "$app" 2>&1 | grep -x "TeamIdentifier=not set"
for code in "$app" "$app"/Contents/MacOS/{nx2potoo,potoo-session}; do codesign --display --requirements - "$code"; done
"$app/Contents/MacOS/nx2potoo" --help > /dev/null

open "$app"
sleep 20
pgrep -x Potoo > /dev/null || {
	find ~/Library/Logs/DiagnosticReports -name 'Potoo*' -exec head -c 4000 {} \;
	log show --last 1m --predicate 'process == "amfid" OR eventMessage CONTAINS "Potoo"' --style compact | tail -40
	exit 1
}
pkill -x Potoo
