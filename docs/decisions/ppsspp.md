# PPSSPP

[PPSSPP](https://github.com/hrydgard/ppsspp) (GPL-2.0-or-later) plays PSP games. It is Potoo's fourth engine, `ppsspp`, for iPhone, iPad and Mac.

- Potoo uses [its own branch](https://github.com/potoo-app/ppsspp) of it: a PPSSPP release and one folder, `potoo/`, with the library Potoo loads. PPSSPP's own files stay as they are, so its next release is a rebase.
- An engine version is a release of that branch, with everything in one archive: the reader and library for the host, the framework for iPhone and iPad, the Mac app, and PPSSPP's assets. Building it on the host was passed on, since a host would need PPSSPP's whole toolchain for the same bytes.

On the build host (`PSPBuild`):

- Nothing is compiled. A build is the engine for the device's system, the assets, and the game's file as it is. PPSSPP reads compressed discs (`.cso`, `.chd`) itself, so unpacking them would only make the download bigger. The engine's parts are the same for every game, so a device downloads and stores them once.
- What a file is comes from the engine's own reader. Videos, PS1 games and programs without a title aren't offered.
- A disc is its disc id (`PSP-ULUS10041`). Homebrew is a digest of its title: the PSP's development kit gives all of it the same disc id, so two homebrew games would share one entry and one set of saves. Another version with another title is another game.
- Two copies of a disc are the same build for cheats and rooms, however they were compressed: its id and version name it. Homebrew seldom counts its versions, so there it is the file.
- Updates and add-ons are `.pkg` files. The reader says which of the two one is, and unpacks it. Each travels as a part of its own, so a new add-on doesn't send the game again. An update raises the version in a build's name, because players in a room need the same one.
- Its host doesn't need a console's keys, which is why each builder says whether it does (`needsConsoleKeys`).

On a Mac (`PotooPPSSPP`):

- A game runs in PPSSPP's own process, as every engine's games do there, because only an app that is signed for it may generate code, and a crash then leaves Potoo running. The branch brings that app: a window, sound and controls around the same library.
- Every player has a memory stick of their own in the game's folder, and only its `PSP/SAVEDATA` is the save. PPSSPP keeps its shader cache on the stick too, so clearing the cache has to look there.
- The files of an update and of add-ons are shown on every player's stick as links in `PSP/GAME/<disc id>`, one for each file. PPSSPP finds them there and starts the newer executable by itself. The folder can't be one link, since games install data of their own in it.
- Saves from elsewhere are the folders with a `PARAM.SFO` on a memory stick, and the disc id their names start with says the game. What a player takes away is a whole stick under the game's id and the player's name, because some games save under another game's id. An engine says how its saves lie outside with `OutsideSaves`.
- The app says on its output when it shows the first picture and when everything is saved and stopped. A keeper that lost the game reads the end from there.

In a room:

- A room stands in for the radio between consoles. PPSSPP needs a server that says which consoles are near each other, and usually that is a public one. Here the host's Potoo is that server (`PSPGroupServer`), written in Swift against PPSSPP's protocol, so it runs on every device that can host.
- What the games then say to each other goes over the room's network. The branch has no sockets of its own and calls Potoo instead: directly on iPhone and iPad (`PSPEngineLink`), and through a local socket on a Mac, where the game is another process (`GameLANSocket`). `GameLAN` is the same for both.
- A console's network address is made from its seat (`02:00` and the seat's four bytes), and the group server refuses any other. Two consoles in a room never share one, and nobody can speak for somebody else.
- Every game in a room runs at 100% and without cheats, whatever the player's settings say. The players' consoles have to keep the same time, and a cheat would change the others' game.
- Players need the same disc id and version. PPSSPP can also match some regional versions of a game, which waits in the [queue](../queue.md).

On iPhone and iPad (the same module, `InApp`):

- The game runs in Potoo, and everything around the engine is the runtime the Mac's game apps use (`PotooGameApps`). A `GameLauncher` says how a device runs such games: as programs of their own (`ChildGames`) or inside the app (`PSPGames`). So saves, their history and what is sent have one implementation.
- Leaving the app pauses the game, and iOS may suspend Potoo soon after, so what was saved is kept and sent before it says it is ready for that.
- One loaded copy of the framework plays one game after another, because ending a game frees everything. It needs no fresh copy for each start, as nxnative's does.
- PPSSPP may not generate code there, so it interprets the game's.
- The App Store copy carries the framework, since it may load no code that comes later, and makes a game's parts from files on the device itself (`PSPPreparer`): the disc as it is, and what the engine unpacks of an update or add-on. The engine is loaded once, so it looks into files only while no game runs. In that copy a game's folder has no engine, and a new version of the engine asks for no files again.
- The buttons on the screen are the system's `TouchController`, which looks and feels like other games' and reaches the game as one more controller. They go away while a real controller is connected.
