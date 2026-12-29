#!/usr/bin/env python3

import os
import re
import sys
from urllib.error import HTTPError
from urllib.request import urlopen

latest = f"{os.environ['GITHUB_SERVER_URL']}/{os.environ['GITHUB_REPOSITORY']}/releases/latest"
build = int(sys.argv[1])
try:
    with urlopen(f"{latest}/download/appcast.xml", timeout=30) as answer:
        feed = answer.read().decode()
except HTTPError as error:
    if error.code != 404:
        raise
    try:
        with urlopen(latest, timeout=30) as answer:
            released = "/releases/tag/" in answer.url
    except HTTPError as other:
        if other.code != 404:
            raise
        released = False
    if released:
        raise SystemExit("::error::the latest release has no appcast.xml to compare the build number with")
    raise SystemExit
published = int(re.search(r"<sparkle:version>(\d+)</sparkle:version>", feed)[1])
if build <= published:
    raise SystemExit(f"::error::build {build} isn't higher than the published {published}, so no installed copy would take it")
