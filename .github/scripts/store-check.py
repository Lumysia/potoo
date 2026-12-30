#!/usr/bin/env python3
"""Checks that a built App Store copy carries nothing that has no place in it.

Barred is every module the open copy or the build host links, down to what those bring along, unless
it is named in SHARED or is an engine `Package.swift` picks for the store itself. So a module nobody
has thought about is barred, and one the store starts to link has to be named here first.

`store-check.py` checks the package's dependencies. `store-check.py <PotooStore.app>` also checks a
built copy: no file in it names a barred module, it has no framework or library but those of its
engines, and its Info.plist, like that of each extension, says what a device needs to install it. A
name in a source path doesn't count, since the store's engine list is a link to the open one's
folder, and nor does one in the licence notices, which are the same in both copies.
"""
import json
import plistlib
import re
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
OPEN = ["PotooEnginesOpen", "PotooSessionProgram", "PotooSigning", "PotooUpdates", "nx2potoo"]
MAC_ONLY = {"PotooMacHost"}
ENGINES = "PotooEnginesStore"
STORE = ["PotooAppModel", "PotooAssembly", "PotooBurrow", ENGINES]
SHARED = {
    "BurrowAssembly", "BurrowCore", "Crypto", "GRDB", "PotooBuildFolder", "PotooBurrow", "PotooICloud", "PotooInterface", "PotooOutbox", "PotooSaveSync",
    "PotooSystem", "ZIPFoundation",
}
NOTICES = "Licenses.json"
INSTALLED = ["CFBundleIdentifier", "CFBundleExecutable", "CFBundleShortVersionString", "CFBundleVersion"]


def needs(targets, name, platform=None):
    dependencies = [value for dependency in targets.get(name, []) for value in dependency.values()]
    return {value[0] for value in dependencies if platform is None or builds_on(platform, value)}


def builds_on(platform, dependency):
    conditions = [part["platformNames"] for part in dependency if isinstance(part, dict) and part.get("platformNames")]
    return all(platform in names for names in conditions)


def linked(targets, roots, platform=None):
    """Xcode leaves out a dependency for another platform but links what that one needs, so it is looked through."""
    found, seen, waiting = set(), set(), list(roots)
    while waiting:
        name = waiting.pop()
        if name in seen:
            continue
        seen.add(name)
        found |= needs(targets, name, platform)
        waiting += needs(targets, name)
    return found | set(roots)


def barred_from(targets):
    return linked(targets, OPEN) - SHARED - needs(targets, ENGINES) | MAC_ONLY


def strays(targets):
    return sorted(barred_from(targets) & linked(targets, STORE, "ios"))


def check_the_check(targets):
    for module, stray in [("PotooInstall", "PotooSigning"), ("PotooRooms", "Subprocess"), ("PotooSaves", "PotooBuildHost")]:
        spoilt = targets | {module: [*targets[module], {"byName": [stray, None]}]}
        if stray not in strays(spoilt):
            sys.exit(f"{module} linking {stray} would go unnoticed")


def main():
    manifest = json.loads(subprocess.run(["swift", "package", "dump-package"], cwd=ROOT, check=True, capture_output=True).stdout)
    targets = {target["name"]: target["dependencies"] for target in manifest["targets"]}
    check_the_check(targets)
    if found := strays(targets):
        sys.exit(f"the App Store copy links {', '.join(found)}")
    barred = sorted(barred_from(targets))
    if len(sys.argv) < 2:
        print(f"the App Store copy links none of {', '.join(barred)}")
        return
    app = Path(sys.argv[1])
    files = [path for path in app.rglob("*") if path.is_file() and path.name != NOTICES]
    if not (app / "Info.plist").is_file():
        sys.exit(f"{app} is no built app")
    engines = {f"{target['name']}.framework" for target in manifest["targets"] if target["type"] == "binary"} & {f"{name}.framework" for name in needs(targets, ENGINES)}
    problems = [f"{path.relative_to(app)} is a library of its own" for path in app.glob("Frameworks/*") if path.name not in engines]
    for bundle in [app, *app.glob("PlugIns/*.appex")]:
        info = plistlib.loads((bundle / "Info.plist").read_bytes())
        problems += [f"{(bundle / 'Info.plist').relative_to(app)} has no {key}" for key in INSTALLED if not info.get(key)]
    for path in files:
        content = path.read_bytes()
        problems += [f"{path.relative_to(app)} names {name}" for name in barred if re.search(rb"(?<!Sources/)" + name.encode(), content)]
    if problems:
        sys.exit("\n".join(problems))
    print(f"{len(files)} files name none of {', '.join(barred)}")


main()
