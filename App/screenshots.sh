#!/bin/zsh
set -euo pipefail

usage="usage: App/screenshots.sh <output folder> [variant ...]
Renders every screen in PotooScreens/ScreenTour.swift on fake data, on headless simulators and
in windows on this Mac, once per variant: light, dark, zh-Hans, large-text (default: all; the Mac
has no large-text variant)."

[[ $# -ge 1 ]] || { print -u2 "$usage"; exit 2; }
output=${1:A}
shift
variants=("$@")
(( $#variants )) || variants=(light dark zh-Hans large-text)
here=${0:A:h}
devices=("${(@f)$(<$here/tour-devices.txt)}")
derived=$here/../.build/xcode

cd $here
xcodegen generate --quiet
mkdir -p $output
for device in $devices; do
  nice -n 19 xcodebuild build-for-testing -project Potoo.xcodeproj -scheme Potoo -destination "platform=iOS Simulator,name=$device" -derivedDataPath $derived -jobs 5 -quiet
  for variant in $variants; do
    language=en
    [[ $variant == zh-Hans ]] && language=zh-Hans
    TEST_RUNNER_POTOO_SCREENS_OUT=$output TEST_RUNNER_POTOO_SCREENS_VARIANT=$variant \
      xcodebuild test-without-building -project Potoo.xcodeproj -scheme Potoo -destination "platform=iOS Simulator,name=$device" \
      -derivedDataPath $derived -testLanguage $language -quiet || print -u2 "some screens failed on $device ($variant)"
  done
done
nice -n 19 xcodebuild build-for-testing -project Potoo.xcodeproj -scheme Potoo -destination "platform=macOS" -derivedDataPath $derived -jobs 5 -quiet
for variant in ${variants:#large-text}; do
  language=en
  [[ $variant == zh-Hans ]] && language=zh-Hans
  TEST_RUNNER_POTOO_SCREENS_OUT=$output TEST_RUNNER_POTOO_SCREENS_VARIANT=$variant \
    xcodebuild test-without-building -project Potoo.xcodeproj -scheme Potoo -destination "platform=macOS" \
    -derivedDataPath $derived -testLanguage $language -quiet || print -u2 "some screens failed on the Mac ($variant)"
done
print "screenshots in $output/PotooScreens"
