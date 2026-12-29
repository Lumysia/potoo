#!/usr/bin/env bash
set -euo pipefail

here=$(cd "$(dirname "$0")" && pwd)
cd "$here/../../out"
profile=$RUNNER_TEMP/release.provisionprofile
identity=$(security find-identity -v -p codesigning "$RUNNER_TEMP/release.keychain-db" | awk '/Developer ID Application/ { print $2; exit }')

sign() { codesign --force --timestamp --options runtime --sign "$identity" "$@"; }

notarize() {
	local answer id
	answer=$(xcrun notarytool submit "$1" --key "$RUNNER_TEMP/notary.p8" --key-id "$NOTARY_KEY_ID" --issuer "$NOTARY_ISSUER_ID" --wait --timeout 60m --output-format json)
	id=$(plutil -extract id raw - <<< "$answer")
	if [ "$(plutil -extract status raw - <<< "$answer")" != Accepted ]; then
		xcrun notarytool log "$id" --key "$RUNNER_TEMP/notary.p8" --key-id "$NOTARY_KEY_ID" --issuer "$NOTARY_ISSUER_ID"
		exit 1
	fi
}

security cms -D -i "$profile" -o "$RUNNER_TEMP/profile.plist"
python3 "$here/entitlements.py" mac "$RUNNER_TEMP/profile.plist" > "$RUNNER_TEMP/mac.entitlements"
cp "$profile" Potoo.app/Contents/embedded.provisionprofile
xattr -cr Potoo.app
for framework in Potoo.app/Contents/Frameworks/*; do sign "$framework"; done
sign --identifier io.github.lumysia.potoo.build-host Potoo.app/Contents/MacOS/nx2potoo
sign --identifier io.github.lumysia.potoo.session Potoo.app/Contents/MacOS/potoo-session
sign --entitlements "$RUNNER_TEMP/mac.entitlements" Potoo.app
codesign --verify --deep --strict Potoo.app

ditto -c -k --keepParent Potoo.app "$RUNNER_TEMP/Potoo.zip"
notarize "$RUNNER_TEMP/Potoo.zip"
xcrun stapler staple Potoo.app

mkdir -p disk
ditto Potoo.app disk/Potoo.app
ln -s /Applications disk/Applications
hdiutil create -quiet -volname Potoo -srcfolder disk -format ULFO -fs APFS Potoo.dmg
codesign --force --timestamp --sign "$identity" Potoo.dmg
notarize Potoo.dmg
xcrun stapler staple Potoo.dmg
