# S2Arm

[S2Arm](https://github.com/jhaizhou-ops/S2Arm) (Apache-2.0) rewrites a game's code ahead of time and runs it on a C# host with Ryujinx's services. It takes any 64-bit game rather than a list of ports. It is Potoo's third engine, `s2arm`, for Macs.

On the build host (`S2ArmBuild`):

- The engine is driven as it is, never forked or patched: its one build script (`oneclick.sh`) with the arguments and event stream its own launcher uses. Its local server, `s2armctl`, was passed on: it keeps a library and jobs of its own beside the ones Potoo keeps.
- A version is a commit with the Mac release made from it: `setup.json` names the download and its SHA-256 for each commit, and the app says itself which commit it was made from. The release has every tool built, so a host needs only Xcode beside it. Building the engine from its sources was passed on: a host would need every toolchain the release already brings.
- The release isn't sent on as it is. A build is the release's host program (`engine/S2ArmGame.app`) and the game's folder (`game/`), with its shaders as an archive of their own, and each file from 64 MB up as a part of its own.
- Which file is which game comes from the engine's own reader (`nx_unpack --inspect`). A 32-bit version isn't offered; it still names the game, since an update of the same game can be 64-bit.
- What the engine compiled for one game is kept between builds by content, so a second build of the same game takes minutes. Everything else of a build is made in an empty folder.
- It isn't offered for iPhone and iPad. There the engine is an app of its own and has no way yet to run inside another one; [its issue 3539](https://github.com/jhaizhou-ops/S2Arm/issues/3539) asks for that.

On the Mac that plays (`PotooS2Arm`, with `PotooGameApps` for all it has in common with [MacNativeGames](macnative.md)):

- The host program is set up by environment variables alone, with the names the engine's launcher uses. Everything of a title is in `Engine/s2arm/titles/<title>`, nothing in the person's own S2Arm library.
- The engine reads each player's save from a folder when it starts, then plays on a console storage of its own. Each start makes that storage anew, so the shared store stays the one source; the storage of the session before is kept as `previous`.
- What the game saves is read from that storage while it runs, not from the copy the engine writes back when it quits: a crash writes nothing back. A saved state there is swapped in whole, so one made right before a crash counts, unlike a MacNativeGames port's.
- The two halves of a user's id are swapped for this engine. It shows a game the first half first and nxnative the second, so the same text would be two users, and games that keep the id in their saves would take the person for someone else.
- When the engine says it can't read a save, the session is stopped before the game shows anything. It would go on with an empty save, and the person's own would be replaced by it.
- S2Arm's own stages say little: the last of four is nearly the whole build, and each report repeats every counter, finished ones too. The adapter makes steps of its long counters instead, each with the share of the build it took in a measured build with nothing cached (`EngineBuildEvent.stepStarted(share:)`). A counter upstream renames leaves the bar at the step before it until the next one it knows.
