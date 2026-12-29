#!/usr/bin/env python3

import plistlib
import sys

KERNEL = "com.apple.developer.kernel."

if sys.argv[1] == "ios":
    wanted = {
        KERNEL + "increased-memory-limit": True,
        KERNEL + "extended-virtual-addressing": True,
    }
else:
    with open(sys.argv[2], "rb") as file:
        granted = plistlib.load(file)["Entitlements"]
    containers = granted["com.apple.developer.ubiquity-container-identifiers"]
    wanted = {
        "com.apple.application-identifier": granted["com.apple.application-identifier"],
        "com.apple.developer.team-identifier": granted["com.apple.developer.team-identifier"],
        "com.apple.developer.icloud-container-identifiers": containers,
        "com.apple.developer.ubiquity-container-identifiers": containers,
        "com.apple.developer.icloud-services": ["CloudDocuments"],
        "com.apple.security.device.audio-input": True,
        "com.apple.security.device.camera": True,
    }
sys.stdout.buffer.write(plistlib.dumps(wanted))
