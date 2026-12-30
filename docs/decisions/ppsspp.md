# PPSSPP

[PPSSPP](https://github.com/hrydgard/ppsspp) (GPL-2.0-or-later) plays PSP games. It is Potoo's fourth engine, `ppsspp`, for iPhone, iPad and Mac.

- Potoo uses [its own branch](https://github.com/potoo-app/ppsspp) of it: a PPSSPP release and one folder, `potoo/`, with the library Potoo loads. PPSSPP's own files stay as they are, so its next release is a rebase.
- An engine version is a release of that branch, with everything in one archive: the reader and library for the host, the framework for iPhone and iPad, the Mac app, and PPSSPP's assets. Building it on the host was passed on, since a host would need PPSSPP's whole toolchain for the same bytes.

On the build host (`PSPBuild`):

- Nothing is compiled. A build is the engine for the device's system, the assets, and the game's file as it is. PPSSPP reads compressed discs (`.cso`, `.chd`) itself, so unpacking them would only make the download bigger. The engine's parts are the same for every game, so a device downloads and stores them once.
- What a file is comes from the engine's own reader. Videos, PS1 games, updates and programs without a title aren't offered.
- A disc is its disc id (`PSP-ULUS10041`). Homebrew is a digest of its title: the PSP's development kit gives all of it the same disc id, so two homebrew games would share one entry and one set of saves. Another version with another title is another game.
- Two copies of a disc are the same build for cheats and rooms, however they were compressed: its id and version name it. Homebrew seldom counts its versions, so there it is the file.
- Its host doesn't need a console's keys, which is why each builder says whether it does (`needsConsoleKeys`).

On a Mac (`PotooPPSSPP`):

- A game runs in PPSSPP's own process, as every engine's games do there, because only an app that is signed for it may generate code, and a crash then leaves Potoo running. The branch brings that app: a window, sound and controls around the same library.
- Every player has a memory stick of their own in the game's folder, and only its `PSP/SAVEDATA` is the save. PPSSPP keeps its shader cache on the stick too, so clearing the cache has to look there.
- The app says on its output when it shows the first picture and when everything is saved and stopped. A keeper that lost the game reads the end from there.
