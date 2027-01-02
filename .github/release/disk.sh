#!/usr/bin/env bash
# disk.sh <app> <image>: packs an app as the disk image people install it from. Needs Python 3.11.
set -euo pipefail
umask 022

app=$1 image=$2
here=$(cd "$(dirname "$0")" && pwd)/disk
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

"${PYTHON:-python3}" -m venv "$work/python"
"$work/python/bin/pip" install --quiet --disable-pip-version-check --require-hashes --only-binary :all: -r "$here/requirements.txt"

sed 's/width="720" height="460"/width="1440" height="920"/' "$here/background.svg" > "$work/large.svg"
sips -s format png "$here/background.svg" --out "$work/background.png" > /dev/null
sips -s format png "$work/large.svg" --out "$work/background@2x.png" > /dev/null

"$work/python/bin/dmgbuild" -s "$here/layout.py" -D app="$app" -D background="$work/background.png" \
	"$(basename "$app" .app)" "$image"
