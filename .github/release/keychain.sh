#!/usr/bin/env bash
set -euo pipefail
umask 077

keychain=$RUNNER_TEMP/release.keychain-db
p12=$RUNNER_TEMP/certificate.p12

case $1 in
open)
	lock=$(openssl rand -hex 24)
	base64 --decode <<< "$CERTIFICATE" > "$p12"
	base64 --decode <<< "$PROFILE" > "$RUNNER_TEMP/release.provisionprofile"
	printf '%s\n' "$NOTARY_KEY" > "$RUNNER_TEMP/notary.p8"
	security create-keychain -p "$lock" "$keychain"
	security set-keychain-settings -lut 7200 "$keychain"
	security unlock-keychain -p "$lock" "$keychain"
	security import "$p12" -k "$keychain" -P "$PASSWORD" -T /usr/bin/codesign > /dev/null
	security set-key-partition-list -S apple-tool:,apple: -s -k "$lock" "$keychain" > /dev/null
	security list-keychains -d user -s "$keychain" login.keychain-db
	rm -f "$p12"
	security find-identity -v -p codesigning "$keychain" | grep -c 'Developer ID Application'
	;;
close)
	security delete-keychain "$keychain" 2> /dev/null || true
	rm -f "$p12" "$RUNNER_TEMP/release.provisionprofile" "$RUNNER_TEMP/notary.p8"
	;;
esac
