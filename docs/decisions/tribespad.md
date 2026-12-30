# TribesPad

[TribesPad](https://github.com/chrissotraidis/tribespad) plays Tribes 2 on a Mac. It is Potoo's fifth engine, `tribespad`, and the first that isn't for a console: it knows one PC game and nothing else.

- It shows that a platform and an engine are enough for a port. `PotooPC` says what a PC game is, `PotooTribesPad` how this one runs, and `TribesPadBuild` how it is made. The library, saves, sessions and build host needed no change for it.
- Potoo uses [its own branch](https://github.com/potoo-app/tribespad), a few small changes to the port: a storage folder given from outside, no online play, a line on the output with the first picture, and no menus for choosing another installer.
- A PC game is `PC-<name>`, and this one `PC-TRIBES-2`. The name comes from the engine's catalog, since a PC installer has no id inside.

On the build host:

- The game's file is the publisher's own installer, known by its size and digest. The port translates that one program and no other, so another file is never offered.
- The port's code is translated ahead of time from the installer, so the app holds the game and can't come from a release. The release of the branch is only its source, and each host builds its own app: about half an hour and ten gigabytes. It is made in a copy of the source, which goes away whether the build worked or not.
- The port's script takes LLVM and a few more tools from Homebrew. A host without them says which ones to install, and Potoo installs nothing by itself. The port names the exact version of LLVM in its `padmint.json`, and Potoo looks for that one.
- A setup file can name an app that was already built from the same commit (`built`). The host then only packs it.
- The source is unpacked in the engines' folder in Caches, because the port can't be built in a path with a space.

On a Mac:

- The app is started with its game chosen, so its own picker never shows.
- What a player has are the prefs: controls, warriors and options. The port follows no links in its storage, so the player's own are moved in before the start and taken from there afterwards, once a minute and at the end. Somebody without any gets the ones that come with the app.
- The port installs the game in its storage once, for all players.
- Online play needs the community's login and server list, so it shows as not available, and the port is started with its LAN side only. It then opens no connection to the outside: names aren't looked up, and only this Mac can be connected to.

In a room:

- The game's own LAN mode is what friends play. One starts a game in it, and the others find it in the game's list as if they sat in the same house.
- The port sends none of its game traffic over the Mac's network. Every packet stays in its process, and in a room it also goes to Potoo through a local socket (`GameLANSocket`), the same one a PSP game on a Mac uses. So a game alone never asks for the local network, and one in a room is seen only by that room.
- A room for it has no server of its own (`onlineServices` is empty), because the game finds the others by asking everybody on the LAN.
