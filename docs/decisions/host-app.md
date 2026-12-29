# The app that is only a build host

- A Mac that builds for others needs no games, players or saves, so `Potoo Build Host.app` is Potoo's build host pages and the same `nx2potoo` in an app of its own. A command line only install was passed on for now: macOS ties background work, its approval and the local network permission to an app a person can see in System Settings.
- Both apps can be on one Mac. `HostApp` names which one a host belongs to, and everything that must differ comes from it: the identifier, the launch agent, the home folder, the console keys and the engine tools. Sharing one host between the apps was passed on, because removing either app would then take the other's host. The tools aren't shared either, since two hosts would fetch and delete the same folder at once.
- The app has no player and no online identity. The host asks nobody to be its owner; its friend code is on the page, and everyone who adds it, the owner's own devices included, waits there until they are allowed.
- What both apps show is in `App/Common`, a folder both targets build. A package target was passed on: the views read their colours and strings from the app's own bundle.
- Removing the host removes the app's data too and quits it, because nothing else is left in it. Builds the person keeps stay in its folder.
- Its icon is Potoo's with a blue field (`App/Icon/host/icon.svg`), so the two can be told apart in the Dock.
- It updates itself as Potoo does, and never waits for a build: the host runs apart from the app and takes over the new program between builds.
