# Changelog

## Unreleased

- Players: a device has players, each with their own library, settings, saves, play history and optional online identity; the app opens for one player at a time and switching reopens it, and it can ask who plays at launch. Local players keep saves on the device; an online player's saves sync through a folder of their own. Existing personal data and the old single identity aren't carried over.
- The app for iPhone, iPad and Mac: one window with the library as its first section, recently played games first, search, an installed-only filter and sorting by name, in English and Simplified Chinese.
- Interface package: the protocols between the app and the outside world, every module's public surface, shared value types, registries and the data kinds sent through Burrow, with an in-memory fake for each.
- Game library: games, collections and play choices on the device, synced to the player's other devices through Burrow once they have an online identity.
- Installs: games are requested from a build host, downloaded chunk by chunk (only chunks that changed are fetched on an update), checked and laid out for the engine; a new version that fails before its first frame goes back to the last one that worked, and a download that wouldn't fit says how much room it needs and what can be removed. A late withdrawal from another device, an old space prompt, a restart or a cleanup can no longer remove or replace a newer install, and repairs after a restore keep the rollback build when the network is down. A rollback waits until the old build is whole again, and a running game's files stay until it ends. A game's pipeline archive joins it when the host sends it, and the engine's cache can be cleared to make room and goes with the game.
- Build folders: `nx2potoo export` puts a finished build and its pipeline archive into a folder, and the app installs games from such folders (Files app, Finder or a cable on iPhone and iPad) until builds travel over Burrow.
