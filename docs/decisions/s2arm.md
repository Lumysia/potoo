# S2Arm

[S2Arm](https://github.com/jhaizhou-ops/S2Arm) (Apache-2.0) rewrites a game's code ahead of time and runs it on a C# host with Ryujinx's services. It takes any 64-bit game rather than a list of ports. It is Potoo's third engine, `s2arm`, for Macs.

On the build host (`S2ArmBuild`):

- The engine is driven as it is, never forked or patched: its one build script (`oneclick.sh`) with the arguments and event stream its own launcher uses. Its local server, `s2armctl`, was passed on: it keeps a library and jobs of its own beside the ones Potoo keeps.
- A version is a commit with the Mac release made from it: `setup.json` names the download and its SHA-256 for each commit, and the app says itself which commit it was made from. The release has every tool built, so a host needs only Xcode beside it. Building the engine from its sources was passed on: a host would need every toolchain the release already brings.
- The release isn't sent on as it is. A build is the release's host program (`engine/S2ArmGame.app`) and the game's folder (`game/`), with its shaders as an archive of their own, and each file from 32 MB up as a part of its own, which a device stores once; a file inside an archive it stores twice, packed and laid out. The limit was 64 MB, and the shader packs, cut by the engine to just under that (29 in Clubhouse Games: 51, 1.8 GB), were stored twice.
- The engine compiles a game's Metal pipelines ahead of time, which saves stutter and can be nearly half of a build. They stay, but compressed (LZFSE, a file each): the engine does that itself for iPhone, not for Mac, and its Mac program reads both. It unpacks one when the game first needs it, off the rendering thread. Leaving them out was passed on, since the game would then compile while it is played.
- What the engine took out of the game to build from (`extract`, `pkg`, `build`) stays behind; its program never opens it.
- How the adapter packs what the engine made is part of the build key (`MadeGame.packing`), since the engine's commit and the toolchain stay the same when only the packing changes.
- Which file is which game comes from the engine's own reader (`nx_unpack --inspect`). A 32-bit version isn't offered; it still names the game, since an update of the same game can be 64-bit.
- What the engine compiled for one game is kept between builds by content, so a second build of the same game takes minutes. Everything else of a build is made in an empty folder.
- It isn't offered for iPhone and iPad. There the engine is an app of its own and has no way yet to run inside another one; [its issue 3539](https://github.com/jhaizhou-ops/S2Arm/issues/3539) asks for that.

On the Mac that plays (`PotooS2Arm`, with `PotooGameApps` for all it has in common with [MacNativeGames](macnative.md)):

- The host program is set up by environment variables alone, with the names the engine's launcher uses. Everything of a title is in `Engine/s2arm/titles/<title>`, nothing in the person's own S2Arm library.
- The engine reads each player's save from a folder when it starts, then plays on a console storage of its own. Each start makes that storage anew, so the shared store stays the one source; the storage of the session before is kept as `previous`.
- What the game saves is read from that storage while it runs, not from the copy the engine writes back when it quits: a crash writes nothing back. A saved state there is swapped in whole, so one made right before a crash counts, unlike a MacNativeGames port's.
- The two halves of a user's id are swapped for this engine. It shows a game the first half first and nxnative the second, so the same text would be two users, and games that keep the id in their saves would take the person for someone else.
- When the engine says it can't read a save, the session is stopped before the game shows anything. It would go on with an empty save, and the person's own would be replaced by it.
- Cheats and mods that replace game files are the same ones nxnative plays, handed over in the engine's folders. nxnative lets the first of two mods win and S2Arm the last, so their order is turned round; it follows no links, so they are copied, which costs nothing on the Mac's own disk. Its cheats are read from the files Potoo's page writes and written again while the game runs, so one turned on there works at once, as with nxnative. A cheat that changes the game's code does nothing: S2Arm can only build those in, and turning one on would then make the game again. Mods with code aren't offered for the same reason.
- How a game ended is read from the last line of the engine's log when Potoo's session program died before the game, since the engine keeps no record and only the program that started a game learns its exit status.
- S2Arm's own stages say little: the last of four is nearly the whole build, and each report repeats every counter, finished ones too. The adapter makes steps of its long counters instead, each with the share of the build it took in a measured build with nothing cached (`EngineBuildEvent.stepStarted(share:)`). A counter upstream renames leaves the bar at the step before it until the next one it knows.
