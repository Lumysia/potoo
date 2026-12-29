#!/usr/bin/env python3

import json
import os
import plistlib
import re
import subprocess
import sys
from datetime import datetime, timezone
from pathlib import Path

root = Path(__file__).parents[2]
repo = f"https://github.com/{os.environ.get('GITHUB_REPOSITORY', 'Lumysia/potoo')}"
raw = f"https://raw.githubusercontent.com/{os.environ.get('GITHUB_REPOSITORY', 'Lumysia/potoo')}/main"
ipa = root / "out/Potoo.ipa"
info = plistlib.loads(subprocess.run(["unzip", "-p", ipa, "Payload/Potoo.app/Info.plist"], check=True, capture_output=True).stdout)
entitlements = plistlib.loads(subprocess.run([sys.executable, root / ".github/release/entitlements.py", "ios"], check=True, capture_output=True).stdout)
subtitle = "Your games, natively on iPhone, iPad and Mac, with your friends"
screenshots = {
    kind: [f"{raw}/docs/images/{path.name}" for path in sorted((root / "docs/images").glob(f"{kind}-*.png"))]
    for kind in ("iphone", "ipad")
}
app = {
    "name": "Potoo",
    "bundleIdentifier": info["CFBundleIdentifier"],
    "developerName": "Lumysia",
    "subtitle": subtitle,
    "localizedDescription": "A game library and launcher with friends, chat and rooms built in. Games are prepared by a Mac you own from your own dumps, then run natively here. Potoo contains no games, keys or firmware.",
    "iconURL": f"{raw}/docs/images/icon.png",
    "category": "games",
    "screenshots": {kind: urls for kind, urls in screenshots.items() if urls},
    "versions": [
        {
            "version": info["CFBundleShortVersionString"],
            "buildVersion": info["CFBundleVersion"],
            "date": datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
            "localizedDescription": f"What changed: {repo}/releases/tag/{sys.argv[1]}",
            "downloadURL": f"{repo}/releases/download/{sys.argv[1]}/{ipa.name}",
            "size": ipa.stat().st_size,
            "minOSVersion": info["MinimumOSVersion"],
        }
    ],
    "appPermissions": {
        "entitlements": sorted(entitlements),
        "privacy": {key: text for key, text in sorted(info.items()) if re.fullmatch(r"NS\w+UsageDescription", key)},
    },
}
source = {
    "name": "Potoo",
    "subtitle": subtitle,
    "website": repo,
    "iconURL": app["iconURL"],
    "apps": [app],
    "news": [],
}
json.dump(source, sys.stdout, indent=2, ensure_ascii=False)
