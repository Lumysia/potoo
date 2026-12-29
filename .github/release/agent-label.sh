#!/usr/bin/env bash
set -euo pipefail

app=$1
signature=$(codesign --display --verbose=3 "$app/Contents/MacOS/nx2potoo" 2>&1)
signer=$(sed -n 's/^TeamIdentifier=//p' <<< "$signature")
if [ -z "$signer" ] || [ "$signer" = "not set" ]; then signer=$(sed -n 's/^CDHash=//p' <<< "$signature"); fi
[ -n "$signer" ]
for agent in "$app"/Contents/Library/LaunchAgents/*.plist; do
	plutil -replace Label -string "$(basename "$agent" .plist).$signer" "$agent"
done
