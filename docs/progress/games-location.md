# Games location (Mac)

Estimate: 60%

Goal: a Mac player can keep games on another drive. One "Games Location" in Settings, the installs folder moves there whole, and a game whose drive isn't connected says so instead of downloading again or failing oddly.

## Design

- **One fact, one writer, read live.** The location is a device file beside `device-id` (`games-location.json`: the games folder's path, and the folder being left while a move cleans up). No file means the default, `installs` in the app's folder. `LiveStorage` owns it: it reads the file at device open, keeps the current value behind a lock, and `folder(.installs)` always answers from it, so after a move the installer, Burrow's file roots and the build client of the reopened player part read the new place without a restart (the device parts stay open across a reopen).
- **Space is measured where the games are.** `AppStorage.availableBytes(in:)` takes the folder; the installer asks for `.installs`. It is the volume's real free space (statvfs), not "available for important usage", which counts purgeable space a plain write can't get (and reads 0 from a plain process on the Mac). The space reserve is one constant, `FreeSpace.reserve`, in the interface.
- **The move copies the installs folder whole, keeping its hard links.** A stored chunk is copied once; every build file that is a link to it becomes a link to the copy (inode map, like `rsync -H`), other files are copied, symbolic links are made again. Builds are whole the moment the move ends, nothing goes through the installer's repair, the engine isn't involved, and downloads in progress carry over. On the same volume it is one rename. Games go in a `Potoo Games` folder inside the chosen folder, so choosing a drive itself is fine.
- **Order, so a quit at any point loses nothing.** Copy into a hidden staging folder beside the target, rename it to the target, write the location (with the old folder as `leaving`), delete the old folder, write the location without `leaving`. A quit during the copy leaves the old location in use and the staging folder is replaced by the next move; a quit during deletion is finished at the next device open.
- **Moving happens with the player's part closed.** `PlayersModel.moveGames(to:)` refuses while `switchBlocker` says so, closes the player's part (phase `movingGames` with byte progress and Cancel), moves, and reopens the player.
- **Refusals before anything moves**, each a `Reason`: the current location's drive isn't connected, the chosen folder isn't there, the target is inside the current games folder or holds it, a `Potoo Games` folder with something in it is already there, the volume can't hold hard links (checked by linking a test file there; exFAT/FAT and network shares can't), or there isn't room for the copy plus the reserve.
- **A drive that isn't connected** (part 1): nothing is created, written, deleted or collected there; games say "Connect '<drive>' to play the games kept on it" and come back on mount (NSWorkspace did-mount/did-unmount, a change signal).
- **Settings > Storage > Games Location** (Mac only): the folder, its drive's free space or "not connected", Change… (folder picker), Use Default, Show in Finder. A confirmation shows the size to move and says games can't be played until it's done and that the drive must be connected to play.

## Follow-ups (queue)

- A build host on the same Mac whose store is on the same volume as the games location could hand chunks over by hard link instead of transferring them.
- Several library folders with a per-game choice, if one location turns out not to be enough.
- A move interrupted by a quit starts its copy over; it could keep the staged files that are whole.
- Games on a drive that's gone for good can't be left behind from Settings ("forget them and use the default").

## Done

- Part 1 (draft PR #244, branch `feat/games-location`): `InstallFolder` no longer creates folders in `init`. `available()` is the one check that creates them only when the root's drive is connected, and `unavailable` gives `gamesLocationDisconnected` (details `volume`). `startDownload`, `keep` and `collect` go through it. `GameInstaller.start()` follows the records and does the file work only once the folder is available; `drivesChanged()` does it later, called from the assembly on `DriveChanges.stream()`. Tests: `GamesDriveTests`. Linux suite 627 pass.
- Plan revised by the second worker: live location (the draft read it once at device open, so a move needed a restart), space measured on the games' volume (the draft kept measuring the app's disk), whole-folder copy keeping hard links instead of copying `chunks/` and repairing every build afterwards.

## Next

1. `LiveStorage` location file and live value; `availableBytes(in:)`; `FreeSpace.reserve`. Tests in `PotooSystemTests`.
2. `FolderCopy` (hard-link-keeping copy with progress) and `LiveGamesStorage` (plan, refusals, move) in `PotooSystem`; `GamesStorage` protocol, `GamesLocation`, `GamesMove` in the interface with `FakeGamesStorage`. Tests for each refusal, the copy keeping links, the order and the `leaving` cleanup.
3. App layer: `PlayerStacks.games`, `PlayersModel.moveGames(to:)` and the `movingGames` phase, `GamesLocationModel`. TestStacks fake.
4. Settings > Storage tab, main-window move progress, strings in English and Simplified Chinese; Mac screenshots light, dark, Chinese.
5. Install through the kit only after the lead says she has quit Potoo.
