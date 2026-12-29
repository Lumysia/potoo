#!/usr/bin/env python3

import os
import re
import subprocess
from pathlib import Path

project = Path(__file__).parents[2] / "App/project.yml"

if os.environ.get("GITHUB_REF_TYPE") == "tag":
    tag = os.environ["GITHUB_REF_NAME"]
    if not re.fullmatch(r"v\d+\.\d+\.\d+", tag):
        raise SystemExit(f"::error::{tag} is not a version like v0.1.0")
    version = tag[1:]
else:
    version = re.search(r"MARKETING_VERSION: (\S+)", project.read_text())[1]
    tag = f"rehearsal-{os.environ.get('GITHUB_RUN_ID', 'local')}"

build = subprocess.run(["git", "rev-list", "--count", "HEAD"], check=True, capture_output=True, text=True).stdout.strip()
print(f"version={version}\nbuild={build}\ntag={tag}")
