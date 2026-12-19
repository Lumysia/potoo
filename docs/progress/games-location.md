# Games location (Mac)

Goal: a Mac player can keep games on another drive. One "Games Location" in Settings, the installs folder moves there whole, and a game whose drive isn't connected says so instead of downloading again or failing oddly.

## Design

- **One fact, one writer.** The location is a device file beside `device-id` (`games-location.json`, the folder's path), written only by the move. No file means the default, `installs` in the app's folder. `LiveStorage` reads it at device open and `folder(.installs)` returns it, so the installer, Burrow's file roots and the build client keep reading one place.
- **Moving happens with the player's part closed.** Burrow's file roots and the installer's folder are fixed while a player's part is open, so the app closes it (the same path as switching players, refused by `switchBlocker` while a game or room runs), moves, and opens it again. The move copies only `chunks/` to the new folder: copy to a `.partial` name, then rename, read-only like every stored chunk. It writes the location file and then deletes the old installs folder. Builds aren't copied: on reopening, the installer's startup repair finds builds that aren't whole and lays them out again from the chunks by hard links, in seconds. Downloads in progress aren't carried over; they start again.
- **Refusals before anything moves**, each a `Reason` with numeric details: the folder isn't connected, it is inside the current location, its volume can't hold hard links (checked by linking a test file there, since exFAT/FAT and network shares can't), or there isn't room for the chunks plus the reserve. Moving within one volume is a rename.
- **A drive that isn't connected.** `FolderPresence.of` the location is `disconnected`: nothing is created on it (`InstallFolder` must not run `createDirectory`, since that would make `/Volumes/<name>` on the internal disk). The installer starts without settling, collecting or downloading. Every game's state is blocked with `gamesLocationDisconnected` (volume name in details), and prepare, verify and delete throw it. When the volume mounts (NSWorkspace did-mount notification, a change signal, not polling), the installer does the startup work it skipped. `missing` (drive there, folder gone) is the same as a deleted installs folder: the records stay and repair downloads again.
- **Settings > Games Location** (Mac only): the folder, its free space, Change… (folder picker, can create a folder) and Use Default. A confirmation shows the size to move and says games can't be played until it's done, and that the drive must be connected to play. A full-window progress shows bytes moved while the player's part is closed.

## Follow-ups (queue)

- A build host on the same Mac whose store is on the same volume as the games location could hand chunks over by hard link instead of transferring them.
- Several library folders with a per-game choice, if one location turns out not to be enough.

## Done

- Part 1 (draft PR #244, branch `feat/games-location`): `InstallFolder` no longer creates folders in `init`. `available()` is the one check that creates them only when the root's drive is connected, and `unavailable` gives `gamesLocationDisconnected` (details `volume`). `startDownload`, `keep` and `collect` go through it, so nothing is written, deleted or collected on a drive that isn't connected. `GameInstaller.start()` follows the records and does the file work (settle, collect, caches, archives, held reports) only once the folder is available. `drivesChanged()` does it later, called from the assembly on `DriveChanges.stream()` (NSWorkspace did-mount and did-unmount; silent off macOS). A current build's state is blocked with that reason while the drive is away. The reason passes (`Reason.passes`) and has an English message; Simplified Chinese is in Localizable.xcstrings. Tests: `GamesDriveTests` (nothing created on a missing drive; games keep records and files, say why, and come back with the drive). Linux suite 627 pass. `GameInstaller` and the test rig take `volumes:` so tests can stand in for `/Volumes`.
- Not yet compiled on macOS: `DriveChanges.swift` and the Assembly changes; #244's macOS CI leg is the first compile.

## Next

1. The location itself: a device file `games-location.json` (path) beside `device-id`. `LiveStorage` reads it, `folder(.installs)` returns it, and `LiveStorage.init` must not create the installs folder when it's on a disconnected drive (today it creates every `AppFolder`). A `GamesLocation` value (folder, isDefault, presence, availableBytes) for the UI, and its fake.
2. The move, in `PotooInstall` (it knows the layout): copy `chunks/` to the new root (`.partial` then rename, mode 0444), with byte progress. Refusals before anything moves: disconnected, inside the current location, no hard links (link a test file), not enough space for the chunks plus `GameInstaller.reserve`. Same volume means a rename. Write the location file, then delete the old installs folder. Tests for each refusal and for "reopen repairs builds from the moved chunks by links".
3. App layer: `PlayerStacks` gets the location and `moveGames(to:)`. `PlayersModel` refuses while `switchBlocker` says so, closes the player's part, moves with a full-window progress, then reopens. Fakes in `PotooTestWorld`.
4. Settings > Games Location (Mac only): folder, free space, Change… (folder picker that can create a folder), Use Default, confirmation with the size and the "drive must be connected to play" note; strings in English and Simplified Chinese; screenshots on the Mac at 800/1200/1680 pt, light and dark.
5. Install through the kit only after the lead says she has quit Potoo.
