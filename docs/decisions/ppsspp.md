# PPSSPP

[PPSSPP](https://github.com/hrydgard/ppsspp) (GPL-2.0-or-later) plays PSP games. It is Potoo's fourth engine, `ppsspp`, for iPhone, iPad and Mac.

- [psp-engine](https://github.com/potoo-app/psp-engine) builds it: PPSSPP's release as it is, and beside it the library Potoo loads, which PPSSPP's own build takes in through a hook. A fork was tried first and dropped, because every PPSSPP release then meant merging by hand.
- It follows PPSSPP by itself. A new PPSSPP release is built and tested, and published if everything passes, so a build host has it without anybody doing something. If it doesn't pass, hosts keep the last good one.
- Potoo on iPhone and iPad downloads the framework when a PSP game first needs it, checks it against the digest GitHub gives for the release, and signs it like a game's own code (`DownloadedFramework`). It looks for a newer release once a day and signs that one before it takes the old one's place, for the next game. So the engine is updated without the app, and who plays no PSP games never downloads it. A release that an older Potoo can't load needs another file name, because Potoo passes over releases without the file it asks for.
- The App Store copy may load no code that comes later, so the framework is inside it. The engine's entry in `Package.swift` says that it can be had both ways (`code`), and each copy takes the first way it is allowed. A daily job builds the App Store copy with the newest engine release and commits the new pin to `main` only after that build, so `main` never holds one that doesn't build. If it fails, the job opens an issue and leaves the pin.
- An engine version is a release of that repository, named after PPSSPP's (`2.0.2-potoo.1`), with everything in one archive: the reader and library for the host, the framework for iPhone and iPad, the Mac app, and PPSSPP's assets. Building it on the host was passed on, since a host would need PPSSPP's whole toolchain for the same bytes.

On the build host (`PSPBuild`):

- Nothing is compiled. A build is the engine for the device's system, the assets, and the game's file as it is. PPSSPP reads compressed discs (`.cso`, `.chd`) itself, so unpacking them would only make the download bigger. The engine's parts are the same for every game, so a device downloads and stores them once.
- What a file is comes from the engine's own reader. Videos, PS1 games and programs without a title aren't offered.
- A disc is its disc id (`PSP-ULUS10041`). Homebrew is a digest of its title: the PSP's development kit gives all of it the same disc id, so two homebrew games would share one entry and one set of saves. Another version with another title is another game.
- Two copies of a disc are the same build for cheats and rooms, however they were compressed: its id and version name it. Homebrew seldom counts its versions, so there it is the file.
- Updates and add-ons are `.pkg` files, and so are whole games from the store. The reader says which one is, and unpacks it. Of a whole game the `EBOOT.PBP` is the game's file, and what lay beside it goes to the memory stick with the add-ons. What a PSP installed itself is a folder of loose files on its memory stick, and a library takes files, so that folder comes as a `.zip`. It counts as one add-on, or as the update when an update is in it. Each travels as a part of its own, so a new add-on doesn't send the game again. An update raises the version in a build's name, because players in a room need the same one.
- Its host doesn't need a console's keys, which is why each builder says whether it does (`needsConsoleKeys`).

On a Mac (`PotooPPSSPP`):

- A game runs in PPSSPP's own process, as every engine's games do there, because only an app that is signed for it may generate code, and a crash then leaves Potoo running. The engine brings that app: a window, sound and controls around the same library.
- Every player has a memory stick of their own in the game's folder, and only its `PSP/SAVEDATA` is the save. PPSSPP keeps its shader cache on the stick too, so clearing the cache has to look there.
- The files of an update and of add-ons are shown on every player's stick as links in `PSP/GAME/<disc id>`, one for each file. PPSSPP finds them there and starts the newer executable by itself. The folder can't be one link, since games install data of their own in it.
- Saves from elsewhere are the folders with a `PARAM.SFO` on a memory stick, and the disc id their names start with says the game. What a player takes away is a whole stick under the game's id and the player's name, because some games save under another game's id. An engine says how its saves lie outside with `OutsideSaves`.
- Some games read the save of another, such as an earlier part's. On a PSP all saves share one stick; here each game has its own, so a start copies the player's saves of their other PSP games to a second stick (`others`), and the engine shows them beside the game's own. They aren't put among the game's saves, because everything there is kept and synced as that game's. The engine only reads the second stick: a save the game changes becomes a copy among its own, and the other game's save stays as it was.
- A patch for the disc, such as a translation, is a mod (`.ppf`, `.xdelta`), so it can be turned off and shared, and a room only takes players with the same one. The engine applies it when the game starts, because it reads every kind of disc, and writes an ISO that is kept until the disc or the patch changes. On an Apple device that ISO shares what is the same with the disc it came from, unless that one is compressed. A patch says itself whether it fits the disc, and one that doesn't keeps the game from starting: without it the player would get another game than they chose.
- The app says on its output when it shows the first picture and when everything is saved and stopped. A keeper that lost the game reads the end from there.

In a room:

- A room stands in for the radio between consoles. PPSSPP needs a server that says which consoles are near each other, and usually that is a public one. Here the host's Potoo is that server (`PSPGroupServer`), written in Swift against PPSSPP's protocol, so it runs on every device that can host.
- What the games then say to each other goes over the room's network. The engine has no sockets of its own and calls Potoo instead: directly on iPhone and iPad (`PSPEngineLink`), and through a local socket on a Mac, where the game is another process (`PSPLanSocket`). `PSPLan` is the same for both.
- A console's network address is made from its seat (`02:00` and the seat's four bytes), and the group server refuses any other. Two consoles in a room never share one, and nobody can speak for somebody else.
- Every game in a room runs at 100% and without cheats, whatever the player's settings say. The players' consoles have to keep the same time, and a cheat would change the others' game.
- Players need the same disc id and version, or discs of one game from two regions. PPSSPP keeps a list of those, which every engine release brings along (`pairs.json`). Each region numbers its discs for itself, so between them only an update has to be the same.

On iPhone and iPad (the same module, `InApp`):

- The game runs in Potoo, and everything around the engine is the runtime the Mac's game apps use (`PotooGameApps`). A `GameLauncher` says how a device runs such games: as programs of their own (`ChildGames`) or inside the app (`PSPGames`). So saves, their history and what is sent have one implementation.
- Leaving the app pauses the game, and iOS may suspend Potoo soon after, so what was saved is kept and sent before it says it is ready for that.
- One loaded copy of the framework plays one game after another, because ending a game frees everything. It needs no fresh copy for each start, as nxnative's does.
- PPSSPP may not generate code there, so it interprets the game's.
- An iPhone or iPad makes a game's parts from files on the device itself (`PSPPreparer`): the disc as it is, and what the engine unpacks of an update or add-on. The engine is loaded once, so it looks into files only while no game runs. The folder of such a game has no engine, and a new version of the engine asks for no files again.
- A game from a build host brings an engine too, usually a newer one, and plays with it where the device can sign it. Elsewhere it plays with the one all PSP games share (`PSPSharedEngine`), downloaded or inside the app. A downloaded one needs a certificate, as a Switch game does, and nothing is downloaded before there is one.
- While friends watch, the engine hands over its picture and `PSPSound` the sound, each as it is shown and played. The console has one player, so a friend who gets a controller presses the same buttons as the player.
- The buttons on the screen are the system's `TouchController`, which looks and feels like other games' and reaches the game as one more controller. They go away while a real controller is connected.
