#!/usr/bin/env bash
set -euo pipefail

root=$(cd "$(dirname "$0")/../.." && pwd)
platform=$1
cd "$root/App"
tools=$(mktemp -d)
curl -fsSL -o "$tools/xcodegen.zip" https://github.com/yonaskolb/XcodeGen/releases/download/2.49.1/xcodegen.zip
echo "85a9fc411a8d0c1679093b9cd56f6cc4d6b360758eb8a0819cc730e10730f63b  $tools/xcodegen.zip" | shasum -a 256 -c --quiet
ditto -x -k "$tools/xcodegen.zip" "$tools"
"$tools/xcodegen/bin/xcodegen" generate --quiet
xcodebuild -resolvePackageDependencies -quiet -project Potoo.xcodeproj -scheme Potoo -derivedDataPath "$root/build"
python3 "$root/.github/scripts/licenses.py" "$root/build/SourcePackages/checkouts" > "$RUNNER_TEMP/Licenses.json"
mv "$RUNNER_TEMP/Licenses.json" Common/Licenses.json

case $platform in
macOS) products=$root/build/Build/Products/Release schemes=(Potoo PotooBuildHost) ;;
iOS) products=$root/build/Build/Products/Release-iphoneos schemes=(Potoo) ;;
esac
for scheme in "${schemes[@]}"; do
	xcodebuild build -quiet -project Potoo.xcodeproj -scheme "$scheme" -configuration Release \
		-destination "generic/platform=$platform" -derivedDataPath "$root/build" \
		MARKETING_VERSION="$VERSION" CURRENT_PROJECT_VERSION="$BUILD" \
		DEBUG_INFORMATION_FORMAT=dwarf-with-dsym DEPLOYMENT_POSTPROCESSING=YES STRIP_INSTALLED_PRODUCT=YES \
		CODE_SIGNING_ALLOWED=NO
done
mkdir -p "$root/out/symbols"
for app in "$products"/Potoo*.app; do ditto "$app" "$root/out/$(basename "$app")"; done
for symbols in "$products"/*.dSYM; do ditto "$symbols" "$root/out/symbols/$(basename "$symbols")"; done
