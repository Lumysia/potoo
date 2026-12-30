# Platforms and engines

Potoo is a launcher for games of any console, and of consoles only: a PC game is out even when a port catalog lists it. Switch is its first platform and PSP is planned as the second; the code still ties some things to Switch, and moves off them step by step.

- A **platform** says what a game is: its ids, files, art, players, buttons, save format, and the kinds of mods and cheats it has. An **engine** says how a game runs: how it is prepared, started and stopped, its settings, and what it can do on this device. They are apart because one platform can have several engines (Switch has three) and one engine can play several platforms.
- Shared code asks the platform or the engine, never which console it is. Only a platform's own module and `PotooAssembly` name a console. Imports hold this: a shared module can't import a platform's module.
- A game's platform is part of its id. Switch ids stay 16 hex digits, and every other platform's start with its name: `PSP-ULUS10041`, `N64-NPFE`. A second field beside the id would reach every record, save folder and message, and need a migration, to say the same thing. An id whose platform this version doesn't know is unknown, never taken for Switch.
- An id is at most 23 characters, because the packed save file keeps it in 24 bytes.
- A port takes its id from its catalog entry, never from a file name. A port of a console's game is still that console's game, played by another engine.
- A save belongs to a save format, not to an engine. Engines that read the same format share one history, so a player can change engines and go on; engines that don't have a history each.
- An engine whose licence asks for its source comes from its own public repository, as a separate download, with the source of each release at the same tag. PPSSPP, for PSP, is the first (`potoo-app/ppsspp`).

## Playing together

- Every console plays through the same rooms. A build says how it can be played together: over the room's LAN, with a service the host runs, or on one screen.
- A service (NEX, NPLN, a PSP group server, Nintendo WFC, a port's own matchmaking) is a module that runs in the room, on the host's device. No room sends a game to a public server, ours or anyone's: such a server can close, and the game with it. Until a game's service is written, its online play shows as not available yet, and its LAN modes work.
- A service is told which seat is calling and doesn't believe what the game says about it. It makes its own identity for a seat (an online account, a network address) from the person, the device and the slot.
- nxroomserver stays the Switch service. Another console's protocol is another module.
