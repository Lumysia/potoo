#!/usr/bin/env python3

import os
import re
import sys
from pathlib import Path
from string import Template

root = Path(__file__).parents[2]
version = sys.argv[1]
changelog = (root / "CHANGELOG.md").read_text()
sections = {}
for part in re.split(r"^## ", changelog, flags=re.M)[1:]:
    title, _, body = part.partition("\n")
    sections[title.strip().removeprefix("v").split()[0]] = body
body = sections.get(version, sections.get("Unreleased", ""))
short = re.search(r"^### In short$(.*?)^### ", body, flags=re.M | re.S)
summary = (short[1] if short else body).strip()
if not summary:
    raise SystemExit(f"::error::CHANGELOG.md says nothing about {version}")
print(summary)
if "--summary" in sys.argv:
    raise SystemExit
print()
print(Template((root / ".github/release/downloads.md").read_text().strip()).substitute(repository=os.environ["GITHUB_REPOSITORY"]))
