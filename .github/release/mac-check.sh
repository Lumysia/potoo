#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/../../out"

check() {
	local name=$1 image=$2 app=$RUNNER_TEMP/$1.app
	hdiutil attach -quiet -nobrowse -mountpoint "$RUNNER_TEMP/disk" "$image"
	for part in .DS_Store .VolumeIcon.icns .background.tiff Applications; do test -s "$RUNNER_TEMP/disk/$part"; done
	ditto "$RUNNER_TEMP/disk/$name.app" "$app"
	hdiutil detach -quiet "$RUNNER_TEMP/disk"
	codesign --verify --deep --strict "$app"
	codesign --display --verbose=2 "$app" 2>&1 | grep -x "TeamIdentifier=not set"
	for code in "$app" "$app"/Contents/MacOS/*; do codesign --display --requirements - "$code"; done
	"$app/Contents/MacOS/nx2potoo" --help > /dev/null

	open "$app"
	sleep 20
	pgrep -x "$name" > /dev/null || {
		find ~/Library/Logs/DiagnosticReports -name "$name*" -exec head -c 4000 {} \;
		log show --last 1m --predicate "process == \"amfid\" OR eventMessage CONTAINS \"$name\"" --style compact | tail -40
		exit 1
	}
	pkill -x "$name"
}

check Potoo Potoo.dmg
check "Potoo Build Host" Potoo-Build-Host.dmg
