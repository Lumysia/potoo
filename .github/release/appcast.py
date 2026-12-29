#!/usr/bin/env python3

import os
import plistlib
import re
import subprocess
import sys
from datetime import datetime, timezone
from email.utils import format_datetime
from pathlib import Path
from xml.sax.saxutils import escape, quoteattr

root = Path(__file__).parents[2]
out = root / "out"
repo = f"{os.environ['GITHUB_SERVER_URL']}/{os.environ['GITHUB_REPOSITORY']}"
tag = sys.argv[1]
page = f"{repo}/releases/tag/{tag}"
key = os.environ["UPDATE_KEY"]
tool = root / "build/SourcePackages/artifacts/sparkle/Sparkle/bin/sign_update"
info = plistlib.loads((out / "Potoo.app/Contents/Info.plist").read_bytes())
version = info["CFBundleShortVersionString"]


def sign(path):
    return subprocess.run([tool, "--ed-key-file", "-", path], input=key, check=True, capture_output=True, text=True).stdout


dmg = out / "Potoo.dmg"
signature = re.search(r'sparkle:edSignature="([^"]+)"', sign(dmg))[1]
notes = subprocess.run([sys.executable, root / ".github/release/notes.py", version, "--summary"], check=True, capture_output=True, text=True).stdout.strip()
feed = out / "appcast.xml"
feed.write_text(f"""<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
  <channel>
    <title>Potoo</title>
    <item>
      <title>{escape(version)}</title>
      <link>{escape(page)}</link>
      <pubDate>{format_datetime(datetime.now(timezone.utc))}</pubDate>
      <sparkle:version>{escape(info["CFBundleVersion"])}</sparkle:version>
      <sparkle:shortVersionString>{escape(version)}</sparkle:shortVersionString>
      <sparkle:minimumSystemVersion>{escape(info["LSMinimumSystemVersion"])}</sparkle:minimumSystemVersion>
      <sparkle:hardwareRequirements>arm64</sparkle:hardwareRequirements>
      <description sparkle:format="markdown">{escape(notes)}</description>
      <enclosure url={quoteattr(f"{repo}/releases/download/{tag}/{dmg.name}")} sparkle:edSignature="{signature}" length="{dmg.stat().st_size}" type="application/octet-stream"/>
    </item>
  </channel>
</rss>
""")
sign(feed)
