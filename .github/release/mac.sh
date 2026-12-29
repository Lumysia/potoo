#!/usr/bin/env bash
set -euo pipefail
umask 077

cd "$(dirname "$0")/../../out"
keychain=$RUNNER_TEMP/release.keychain-db
p12=$RUNNER_TEMP/certificate.p12
identity=-

forget() {
	security delete-keychain "$keychain" 2> /dev/null || true
	rm -f "$p12"
}

unlock() {
	local lock
	lock=$(openssl rand -hex 24)
	base64 --decode <<< "$CERTIFICATE" > "$p12"
	security create-keychain -p "$lock" "$keychain"
	security set-keychain-settings -lut 7200 "$keychain"
	security unlock-keychain -p "$lock" "$keychain"
	security import "$p12" -k "$keychain" -P "$PASSWORD" -T /usr/bin/codesign > /dev/null
	security set-key-partition-list -S apple-tool:,apple: -s -k "$lock" "$keychain" > /dev/null
	security list-keychains -d user -s "$keychain" login.keychain-db
	identity=$(security find-identity -p codesigning "$keychain" | awk '/"Potoo"/ { print $2; exit }')
	[ -n "$identity" ]
}

sign() { codesign --force --timestamp=none --sign "$identity" "$@"; }

name_feed() {
	/usr/libexec/PlistBuddy \
		-c "Merge ../.github/release/updates.plist" \
		-c "Add :SUFeedURL string $GITHUB_SERVER_URL/$GITHUB_REPOSITORY/releases/latest/download/appcast.xml" \
		Potoo.app/Contents/Info.plist
}

sign_updater() {
	local sparkle=Potoo.app/Contents/Frameworks/Sparkle.framework
	rm -rf "$sparkle/XPCServices" "$sparkle/Versions/B/XPCServices"
	sign "$sparkle/Versions/B/Autoupdate"
	sign "$sparkle/Versions/B/Updater.app"
}

trap forget EXIT
if [ -n "$CERTIFICATE" ]; then
	unlock
elif [ "$GITHUB_REF_TYPE" = tag ]; then
	echo "::error::the certificate that keeps people's permissions across updates is missing"
	exit 1
fi

id=$(plutil -extract CFBundleIdentifier raw Potoo.app/Contents/Info.plist)
xattr -cr Potoo.app
name_feed
sign_updater
for framework in Potoo.app/Contents/Frameworks/*; do sign "$framework"; done
sign --identifier "$id.build-host" Potoo.app/Contents/MacOS/nx2potoo
sign --identifier "$id.session" Potoo.app/Contents/MacOS/potoo-session
sign Potoo.app
cp Potoo.app/Contents/Info.plist .

mkdir -p disk
ditto Potoo.app disk/Potoo.app
ln -s /Applications disk/Applications
hdiutil create -quiet -volname Potoo -srcfolder disk -format ULFO -fs APFS Potoo.dmg
chmod 644 Potoo.dmg
