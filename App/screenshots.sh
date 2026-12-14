#!/bin/zsh
set -euo pipefail

usage="usage: App/screenshots.sh <output folder> [variant ...]
Renders every screen in PotooScreens/ScreenTour.swift on fake data, once per device in
tour-devices.txt (simulators by name, and Mac for windows on this Mac) and per variant: light,
dark, zh-Hans, large-text (default: all; the Mac has no large-text variant). POTOO_TOUR_DEVICES,
one device per line, replaces the list."

[[ $# -ge 1 ]] || { print -u2 "$usage"; exit 2; }
output=${1:A}
shift
variants=("$@")
(( $#variants )) || variants=(light dark zh-Hans large-text)
here=${0:A:h}
devices=("${(@f)${POTOO_TOUR_DEVICES:-$(<$here/tour-devices.txt)}}")
derived=$here/../.build/xcode

cd $here
xcodegen generate --quiet
mkdir -p $output
for device in $devices; do
  destination="platform=iOS Simulator,name=$device"
  shown=($variants)
  if [[ $device == Mac ]]; then
    destination="platform=macOS"
    shown=(${variants:#large-text})
  fi
  nice -n 19 xcodebuild build-for-testing -project Potoo.xcodeproj -scheme Potoo -destination $destination -derivedDataPath $derived -jobs 5 -quiet
  for variant in $shown; do
    language=en
    [[ $variant == zh-Hans ]] && language=zh-Hans
    TEST_RUNNER_POTOO_SCREENS_OUT=$output TEST_RUNNER_POTOO_SCREENS_VARIANT=$variant \
      xcodebuild test-without-building -project Potoo.xcodeproj -scheme Potoo -destination $destination \
      -derivedDataPath $derived -testLanguage $language -quiet || print -u2 "some screens failed on $device ($variant)"
  done
done
print "screenshots in $output/PotooScreens"
