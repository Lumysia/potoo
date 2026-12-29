#!/usr/bin/env bash
set -euo pipefail

here=$(cd "$(dirname "$0")" && pwd)
cd "$here/../../out"
python3 "$here/entitlements.py" ios > "$RUNNER_TEMP/ios.entitlements"
xattr -cr Potoo.app
for framework in Potoo.app/Frameworks/*; do codesign --force --sign - "$framework"; done
codesign --force --sign - --entitlements "$RUNNER_TEMP/ios.entitlements" --generate-entitlement-der Potoo.app
codesign --verify --deep --strict Potoo.app
mkdir -p Payload
mv Potoo.app Payload/Potoo.app
zip -qry Potoo.ipa Payload
