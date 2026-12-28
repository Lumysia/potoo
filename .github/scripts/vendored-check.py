#!/usr/bin/env python3
"""Compare the engine files Potoo carries with the engine's main branch, or take them again with --update.

Each `vendor/SOURCE` names the repository, the commit its files are from, and per line the engine's path and where the copy is.
"""
import pathlib
import sys
import urllib.request

root = pathlib.Path(__file__).resolve().parents[2]


def read(url, accept=None):
    request = urllib.request.Request(url, headers={"Accept": accept} if accept else {})
    with urllib.request.urlopen(request, timeout=60) as answer:
        return answer.read()


def main(update):
    stale = 0
    for source in sorted(root.glob("*/*/vendor/SOURCE")):
        head, *rows = source.read_text().splitlines()
        repository, commit = head.split()
        newest = read(f"https://api.github.com/repos/{repository}/commits/main", "application/vnd.github.sha").decode()
        changed = False
        for path, copy in (row.split() for row in rows):
            copy = source.parent / copy
            theirs = read(f"https://raw.githubusercontent.com/{repository}/{newest}/{path}")
            if copy.exists() and copy.read_bytes() == theirs:
                continue
            changed = True
            if update:
                copy.write_bytes(theirs)
            else:
                print(f"{copy.resolve().relative_to(root)} is from {commit[:9]} and differs from {repository} {newest[:9]}")
        if update:
            source.write_text("\n".join([f"{repository} {newest}", *rows]) + "\n")
        elif changed:
            stale += 1
    if stale:
        print("Run .github/scripts/vendored-check.py --update, then the save and room tests.")
    return 1 if stale else 0


sys.exit(main("--update" in sys.argv[1:]))
