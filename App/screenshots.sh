#!/bin/zsh
set -euo pipefail

usage="usage: App/screenshots.sh <output folder> [variant ...]
Builds the app for the iOS simulator and screenshots every screen in tour.txt on headless
simulators, once per variant: light, dark, zh-Hans, large-text, double-length (default: all)."

[[ $# -ge 1 ]] || { print -u2 "$usage"; exit 2; }
output=${1:A}
shift
variants=(${@:-light dark zh-Hans large-text double-length})
here=${0:A:h}
bundle=io.github.lumysia.potoo
devices=("${(@f)$(<$here/tour-devices.txt)}")
derived=$here/../.build/xcode

cd $here
xcodegen generate --quiet
nice -n 19 xcodebuild build -project Potoo.xcodeproj -scheme Potoo -destination 'generic/platform=iOS Simulator' -derivedDataPath $derived -jobs 5 -quiet
app=$derived/Build/Products/Debug-iphonesimulator/Potoo.app
mkdir -p $output

for device in $devices; do
  udid=$(xcrun simctl list devices available -j | python3 -c "import json,sys; print(next(d['udid'] for r in json.load(sys.stdin)['devices'].values() for d in r if d['name']==sys.argv[1]))" "$device")
  xcrun simctl bootstatus $udid -b >/dev/null
  xcrun simctl status_bar $udid override --time 9:41 --batteryState charged --batteryLevel 100
  xcrun simctl install $udid $app
  for variant in $variants; do
    appearance=light language=en size=large extra=()
    case $variant in
      dark) appearance=dark ;;
      zh-Hans) language=zh-Hans ;;
      large-text) size=accessibility-extra-extra-extra-large ;;
      double-length) extra=(-NSDoubleLocalizedStrings YES) ;;
    esac
    xcrun simctl ui $udid appearance $appearance
    xcrun simctl ui $udid content_size $size
    while read -r name world route; do
      [[ -z $name || $name == \#* ]] && continue
      xcrun simctl terminate $udid $bundle 2>/dev/null || true
      xcrun simctl launch $udid $bundle -AppleLanguages "($language)" -PotooWorld $world -PotooRoute $route $extra >/dev/null
      sleep 3
      xcrun simctl io $udid screenshot --type=png "$output/${device// /-}.$variant.$name.png" >/dev/null 2>&1
    done < $here/tour.txt
    xcrun simctl terminate $udid $bundle 2>/dev/null || true
  done
  xcrun simctl ui $udid content_size large
  xcrun simctl ui $udid appearance light
  xcrun simctl status_bar $udid clear
  xcrun simctl shutdown $udid
done
print "screenshots in $output"
