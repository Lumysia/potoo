#!/usr/bin/env python3

import json
import os
import re
import subprocess
import sys
from pathlib import Path

root = Path(__file__).parents[2]
checkouts = Path(sys.argv[1]) if len(sys.argv) > 1 else root / ".build/checkouts"
targets = ["aarch64-apple-darwin", "aarch64-apple-ios"]
crates_of = {"burrow": "shim", "nxroomserver": "."}
names = re.compile(r"^(un)?licen[cs]e|^copying|^notice|^copyright", re.I)
unconditional = {"CC0-1.0", "0BSD", "Unlicense"}
kinds = [
    ("GNU AFFERO GENERAL PUBLIC LICENSE", "AGPL-3.0"),
    ("Mozilla Public License", "MPL-2.0"),
    ("Apache License", "Apache-2.0"),
    ("Permission is hereby granted, free of charge", "MIT"),
    ("This is free and unencumbered software", "Unlicense"),
]


def texts(folder):
    files = [f for f in sorted(folder.iterdir()) if f.is_file() and names.match(f.name) and f.suffix != ".spdx"]
    folders = [d for d in sorted(folder.iterdir()) if d.is_dir() and names.match(d.name)]
    files += [f for d in folders for f in sorted(d.iterdir()) if f.is_file()]
    return [t for f in files if (t := re.sub(r"[ \t\r]+$", "", f.read_text(errors="replace"), flags=re.M).strip())]


def kind(text):
    return next((k for words, k in kinds if words.lower() in text.lower()), None)


def repository():
    origin = subprocess.run(["git", "remote", "get-url", "origin"], cwd=root, check=True, capture_output=True, text=True).stdout
    return os.environ.get("GITHUB_REPOSITORY") or "/".join(re.split("[/:]", origin.strip().removesuffix(".git"))[-2:])


def packages():
    yield {"name": "Potoo", "source": f"https://github.com/{repository()}", "license": "AGPL-3.0", "texts": texts(root)}
    vendored = root / "Sources/NxnativeSaveSync/vendor"
    yield {"name": "nxnative", "source": "https://github.com/nxnative/nxnative", "texts": texts(vendored)}
    for pin in json.loads((root / "Package.resolved").read_text())["pins"]:
        source = pin["location"].removesuffix(".git")
        yield {
            "name": source.rsplit("/", 1)[1],
            "version": pin["state"].get("version"),
            "source": source,
            "texts": texts(checkouts / pin["location"].removesuffix(".git").rsplit("/", 1)[1]),
        }


def cargo(folder, *arguments):
    return subprocess.run(["cargo", *arguments], cwd=folder, check=True, capture_output=True, text=True).stdout


def crates():
    found = {}
    for package, folder in crates_of.items():
        folder = checkouts / package / folder
        wanted = set()
        for target in targets:
            tree = cargo(folder, "tree", "--locked", "--workspace", "--target", target, "-e", "normal,no-proc-macro", "--prefix", "none", "-f", "{p}")
            wanted |= {tuple(line.split()[:2]) for line in tree.splitlines() if line}
        for crate in json.loads(cargo(folder, "metadata", "--locked", "--format-version", "1"))["packages"]:
            if crate["source"] and (crate["name"], "v" + crate["version"]) in wanted:
                found[crate["name"], crate["version"]] = {
                    "name": crate["name"],
                    "version": crate["version"],
                    "source": crate["repository"] or f"https://crates.io/crates/{crate['name']}",
                    "license": crate["license"],
                    "texts": texts(Path(crate["manifest_path"]).parent),
                }
    return [found[key] for key in sorted(found)]


def without_text(entry, standard):
    choices = re.split(r"\s+OR\s+|/", entry["license"].strip("()"))
    for choice in ["Apache-2.0", "MPL-2.0", "MIT"]:
        if choice in choices:
            return [re.sub(r"Copyright \(c\).*", f"Copyright (c) the {entry['name']} authors", standard[choice])]
    return []


rust = {"name": "Rust", "source": "https://github.com/rust-lang/rust", "license": "MIT OR Apache-2.0", "texts": []}
entries = [*packages(), rust, *crates()]
standard = {
    "Apache-2.0": texts(checkouts / "swift-system")[0],
    "MIT": texts(root / "Sources/NxnativeSaveSync/vendor")[0],
    "MPL-2.0": texts(checkouts / "burrow")[0],
}
shared = []
for entry in entries:
    found = entry.pop("texts")
    if not entry.get("license"):
        entry["license"] = kind(found[0])
    if entry["license"] not in unconditional:
        found = found or without_text(entry, standard)
        if not found:
            raise SystemExit(f"::error::no license found for {entry['name']}")
    shared += [text for text in dict.fromkeys(found) if text not in shared]
    entry["texts"] = [shared.index(text) for text in dict.fromkeys(found)]
json.dump({"components": entries, "texts": shared}, sys.stdout, ensure_ascii=False, indent=0, sort_keys=True)
print()
