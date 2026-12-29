#!/usr/bin/env python3

import base64
import os
import plistlib
import subprocess
import sys
import tempfile
from datetime import datetime, timezone
from email.utils import format_datetime
from pathlib import Path
from xml.sax.saxutils import escape, quoteattr

root = Path(__file__).parents[2]
out = root / "out"
repo = f"{os.environ['GITHUB_SERVER_URL']}/{os.environ['GITHUB_REPOSITORY']}"
tag = sys.argv[1]
page = f"{repo}/releases/tag/{tag}"
private_prefix = bytes.fromhex("302e020100300506032b657004220420")
public_prefix = bytes.fromhex("302a300506032b6570032100")


def pem(kind, prefix, key):
    return f"-----BEGIN {kind} KEY-----\n{base64.b64encode(prefix + key).decode()}\n-----END {kind} KEY-----\n".encode()


def keys(expected):
    given = os.environ.get("UPDATE_KEY", "")
    if not given and os.environ.get("GITHUB_REF_TYPE") != "tag":
        print("::notice::this feed is signed with a throwaway key, so no installed copy takes it")
        private = pem("PRIVATE", private_prefix, os.urandom(32))
        return private, subprocess.run(["openssl", "pkey", "-pubout"], input=private, check=True, stdout=subprocess.PIPE).stdout
    try:
        key = base64.b64decode(given, validate=True)
    except ValueError:
        key = b""
    if len(key) != 32:
        raise SystemExit("::error::UPDATE_KEY, the key that signs updates, is missing or isn't 32 bytes in base64")
    return pem("PRIVATE", private_prefix, key), pem("PUBLIC", public_prefix, base64.b64decode(expected))


def sign(path):
    signature = subprocess.run(["openssl", "pkeyutl", "-sign", "-rawin", "-inkey", "/dev/stdin", "-in", path], input=private, check=True, stdout=subprocess.PIPE).stdout
    with tempfile.NamedTemporaryFile() as file:
        file.write(signature)
        file.flush()
        checked = subprocess.run(["openssl", "pkeyutl", "-verify", "-rawin", "-pubin", "-inkey", "/dev/stdin", "-sigfile", file.name, "-in", path], input=public, stdout=subprocess.DEVNULL)
    if checked.returncode:
        raise SystemExit("::error::UPDATE_KEY doesn't belong to the SUPublicEDKey in the app, so no copy would take this update")
    return base64.b64encode(signature).decode()


apps = {"Potoo": "appcast.xml", "Potoo-Build-Host": "appcast-build-host.xml"}
infos = {app: plistlib.loads((out / f"{app}.plist").read_bytes()) for app in apps}
[expected] = {info["SUPublicEDKey"] for info in infos.values()}
[version] = {info["CFBundleShortVersionString"] for info in infos.values()}
private, public = keys(expected)
notes = subprocess.run([sys.executable, root / ".github/release/notes.py", version, "--summary"], check=True, stdout=subprocess.PIPE, text=True).stdout.strip()
for app, name in apps.items():
    info = infos[app]
    dmg = out / f"{app}.dmg"
    feed = out / name
    feed.write_text(f"""<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
  <channel>
    <title>{escape(dmg.stem.replace("-", " "))}</title>
    <sparkle:bundleIdentifier>{escape(info["CFBundleIdentifier"])}</sparkle:bundleIdentifier>
    <item>
      <title>{escape(version)}</title>
      <link>{escape(page)}</link>
      <pubDate>{format_datetime(datetime.now(timezone.utc))}</pubDate>
      <sparkle:version>{escape(info["CFBundleVersion"])}</sparkle:version>
      <sparkle:shortVersionString>{escape(version)}</sparkle:shortVersionString>
      <sparkle:minimumSystemVersion>{escape(info["LSMinimumSystemVersion"])}</sparkle:minimumSystemVersion>
      <sparkle:hardwareRequirements>arm64</sparkle:hardwareRequirements>
      <description sparkle:format="markdown">{escape(notes)}</description>
      <enclosure url={quoteattr(f"{repo}/releases/download/{tag}/{dmg.name}")} sparkle:edSignature="{sign(dmg)}" length="{dmg.stat().st_size}" type="application/octet-stream"/>
    </item>
  </channel>
</rss>
""")
    length = feed.stat().st_size
    signature = sign(feed)
    with feed.open("a") as file:
        file.write(f"<!-- sparkle-signatures:\nedSignature: {signature}\nlength: {length}\n-->\n")
