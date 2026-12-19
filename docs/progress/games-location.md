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

- Nothing yet; branch `feat/games-location`.

## Next

1. `GamesLocation` in `PotooInterface` (current folder, default flag, presence, free bytes; `move(to:progress:)`), fake in `PotooFakes`, live in `PotooAssembly`/`PotooSystem`.
2. `InstallFolder` and `GameInstaller` unavailable mode, with tests that a disconnected location creates nothing.
3. Move, with tests: copy, refusals, link test, old folder removed, reopen repairs builds.
4. App: the model action (close, move, reopen) and the Settings view, strings in English and Simplified Chinese; screenshots on the Mac.
