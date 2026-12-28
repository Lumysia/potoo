#!/usr/bin/env python3
"""Compare the engine files Potoo carries with the engine's main branch, or take them again with --update.

Each `vendor/SOURCE` names the repository, the commit its files are from, and per line the engine's path and where the copy is.
"""
import pathlib
import subprocess
import sys
import tempfile

root = pathlib.Path(__file__).resolve().parents[2]


def git(clone, *arguments):
    return subprocess.run(["git", "-C", clone, *arguments], check=True, stdout=subprocess.PIPE).stdout


def fetch(repository, clone):
    git(clone, "clone", "--quiet", "--depth=1", "--filter=blob:none", "--no-checkout", "--branch=main", f"https://github.com/{repository}.git", ".")
    return git(clone, "rev-parse", "HEAD").decode().strip()


def main(update):
    stale = 0
    for source in sorted(root.glob("*/*/vendor/SOURCE")):
        head, *rows = source.read_text().splitlines()
        repository, commit = head.split()
        changed = False
        with tempfile.TemporaryDirectory() as clone:
            newest = fetch(repository, clone)
            for path, copy in (row.split() for row in rows):
                copy = source.parent / copy
                theirs = git(clone, "show", f"HEAD:{path}")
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
