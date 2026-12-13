# Decisions

Implementation choices and their reasons, grouped by system. Product decisions are in `docs/roadmap.md`; the design is in `docs/architecture.md`.

## Toolchain and language

- Swift 6.4 toolchain (current release), `swift-tools-version: 6.2` in `Package.swift`: 6.2 is the first manifest version with the `.v26` platforms, so Xcode 26 and later and the Linux toolchain all read it.
- Swift 6 language mode with complete strict concurrency checking, the default of that mode.
- Upcoming features `NonisolatedNonsendingByDefault` ([SE-0461](https://github.com/swiftlang/swift-evolution/blob/main/proposals/0461-async-function-isolation.md)) and `InferIsolatedConformances` ([SE-0470](https://github.com/swiftlang/swift-evolution/blob/main/proposals/0470-isolated-conformances.md)) on every target: the set Xcode calls Approachable Concurrency. Nonisolated async functions run on the caller's actor, so helpers called from a module actor need no extra hops or `Sendable` arguments.
- Default isolation ([SE-0466](https://github.com/swiftlang/swift-evolution/blob/main/proposals/0466-control-default-actor-isolation.md)): package targets for interfaces, fakes, modules and the build service stay nonisolated, because modules are actors and the build service runs headless on Linux. App and page-model targets set `MainActor` as their default.
- Minimum OS 26 on iOS, iPadOS and macOS, the floor nxnative's games need.

## Concurrency and change signals

- Page models are `@MainActor @Observable` ([SE-0395](https://github.com/swiftlang/swift-evolution/blob/main/proposals/0395-observability.md)); SwiftUI tracks them directly. `Observations` ([SE-0475](https://github.com/swiftlang/swift-evolution/blob/main/proposals/0475-observed.md)) is there for code that needs an async sequence of an observable model's changes.
- Modules don't use Observation: they are actors whose state lives in their store, and they publish change events as `AsyncStream` that tell readers to re-read.
- `EventHub` (own, about 40 lines on `Mutex`) gives each subscriber its own stream keeping the newest events. Passed on swift-async-algorithms' `share()`: it keeps one shared buffer, so a slow subscriber either holds back the source or makes everyone drop events, while events here are nudges where each reader only needs the latest.
- `ReplayLog` (own, a departure from plain streams) for streams a late subscriber must not miss the start of: a live session's lifecycle and a build request's updates. Elements marked non-replayable (packets) go only to current subscribers, and an element can supersede earlier ones so a late subscriber gets only the latest progress.
- `Mutex` from the standard library's Synchronization module ([SE-0433](https://github.com/swiftlang/swift-evolution/blob/main/proposals/0433-mutex.md)) for the few synchronous shared structures (registries, hubs): available on Linux and every supported OS, no lock dependency.
- Every protocol operation throws `Reason` with typed throws, so "one reason from one place" is checked by the compiler; `Reason(error)` maps cancellation and foreign errors at the edges. Every code is declared once in `Reason.swift` (the initializer from a string is private) because codes travel on the wire in build results and play records; what varies goes in `details` through `.with(_:)`.
- Protocols require `Sendable` and declare async operations, so actors, structs and fakes all conform the same way.

## Interface package

- `PotooInterface` depends only on swift-crypto (for one SHA-256; Burrow depends on it already, and it is CryptoKit on Apple platforms). Burrow's interface is used directly by the modules and the app layer; the interface package only defines the app's own data kinds, so it builds and tests without Burrow.
- One generic `Identifier<Tag>` for every id (titles, people, devices, sessions, digests, settings): a string on the wire, distinct types at compile time, one implementation.
- `Digest` is an opaque `algorithm:value` string. Artifact chunks and workshop files use Burrow's file id, so outputs registered in place in Burrow are matched without a second hash.
- Data kinds name Burrow's categories and merge rules with Burrow's own names (`record`, `message`, `status`; `latestPerKey`, `addRemoveSet`, `growOnlySet`, `perDevice`, `maximum`; readers `own`, `ownAndFriends`), so startup registers each kind with a one-to-one mapping. `DataKinds.all` is the one list of kinds.
- Wire format: JSON with sorted keys, dates rounded to whole milliseconds since 1970, and base64 data, through Foundation's coders; a decoded value encodes to the same bytes again. Equal values give equal bytes (manifest identity hashes them), logs and tests can read it, and it needs no code generation. Passed on Protocol Buffers (a dependency and codegen for what Codable already does) and CBOR (third-party coders).
- A kind decodes every format version up to its own; a newer version or an unknown kind is `Reason.needsNewerApp`, which cards show instead of content.
- One generic `Registry` behind engines, data kinds, workshop kinds and achievement rule sources, so every extension point registers the same way.
- Setting layer resolution (`SettingDefinition.resolve`) lives with the definition format, a departure from the design's split, because the order of layers and which values a registration accepts are part of what a definition means. Values a registration no longer accepts (an option a game update removed) are skipped, not deleted. Storing only values that differ from the layer below stays the settings module's job.
- The build service client fetches chunks (`BuildServiceClient.fetch`), a departure from the design, where the install module used Burrow files directly: the request id gives the client the message the files are attached to, which decides who may fetch them, and the install module stays testable without Burrow. Progress reports reused and downloaded bytes apart.
- `Rooms.attach` returns once packets and seat tables flow and throws if the room is unknown, a departure from a call that blocks for the session: a caller can't lose the first packets, and the bridge keeps running until the session ends.
- The settings module's protocol is `SettingsStore`, not `Settings`, because SwiftUI has a `Settings` scene and the app targets import both.
- `InstallState` keeps the installed build and a preparation in progress apart, so a failed or space-starved update never makes the installed build unlaunchable; `launch` gives the one answer for whether it can start.
- The cloud-versus-local save comparison is `EngineRuntime.saveReport`: only the engine knows its cloud file names and save format. `SaveCloud` offers an account, a folder per game and a download, and never reads a save.
- Seat online accounts come from `EngineRuntime.onlineAccounts`, because the engine's user table holds the accounts the game really logs in with.
- Rooms follow Burrow's room API names: friend rooms with `RoomAccess` all friends (default) or invite only, public rooms as their own kind under a temporary identity, `renewTicket`, approve and deny for public join requests, remove to kick, block per member. A room link is the app's own URL carrying the ticket (`RoomPass.link`). Burrow adds the ticket to the "playing" status of an all-friends room, so `PlayingStatus` carries the room but no ticket.
- Leaderboard bests are grow-only set elements, one per new best, and readers take the best per person and board. Burrow's `maximum` rule merges a number per key and can't carry the clean flag and evidence a score keeps. Only improvements are written, so the set stays small.
- Friend activity is a grow-only set visible to friends with a 30-day retention; each kind has its own setting (`ActivityKind.setting`) so a person can stop sharing one kind.
- Play records are grow-only set elements keyed by session, since each session is settled once and never changes.
- `BuildManifest` keeps base, update and DLC as named fields rather than an engine-defined body. The only engine that needs a build service has console-style sources, the install module resolves those fields from play choices, and an opaque body would hide them from it. A second engine that builds brings its own manifest shape then; without users that needs no compatibility.
- Installs: `InstalledBuild` holds paths valid for one run only (an iOS container moves with every app update) and is not encodable; the engine runtime lays chunks out in the build's folder (`place`) before the switch, and it alone says why an installed build can't launch (`launchBlocker`). Chunk integrity is checked through the build client (`verify`), since chunk digests are Burrow file ids only Burrow recomputes. The fallback is always the last build proven to reach its first frame. Downloads live inside the installs folder, so the switch is a rename on one volume. A not-enough-space failure carries needed and available bytes, and `reclaimable()` lists what the player could delete.
- Saves: which copy a session starts from is decided from a save lineage (`SaveLineage`), not from the engine's own sync base, because the engine can't see the cloud settling a write conflict on its servers and would pull the other device's save silently. The lineage travels in the cloud folder (one append-only file per device, so one writer per file) and works before a device has a Burrow identity. A plan names the cloud version a choice was made against, and the side being replaced is exported as a snapshot.
- Lineage entries name their parents by entry id, not by save digest, because a restore or a choice brings back content the lineage has seen before, and digest parents would close a cycle. A choice between two lines is one entry whose parents are every head and both sides, so there is one head again. A save is clean when nothing unclean is behind it on the line it came from: at a choice only the parents with the chosen content count, so choosing a clean save over an unclean one stays clean, and the reverse does not.
- Save snapshots live in the app's `snapshots` folder, in the engine's own layout: `EngineRuntime.snapshotSave` copies a slot's last commit consistently, also mid-session, and `restoreSave` puts one back while no session runs. The saves module never reads or writes save files.
- `PlayAction.decide` is the one place that turns install state, a build's capabilities and the online identity into what the play button does (start, a choice between offline and together, or why not), so every screen with a play button agrees. A session plan says whether it runs offline and which identity it plays online with.
- The gameplay mod digest rooms compare is one function (`gameplayDigest()` over the play choice's mods): SHA-256 of each mod's kind and files in load order, so host, joiners and play sessions compute the same value. Every mod counts until workshop kinds can say they leave gameplay alone.
- Burrow carries a format version only with messages; record and status payloads only gain optional fields, and a value an older app can't read is skipped.

## Dependencies

- Burrow (github.com/Lumysia/burrow, MPL-2.0), pinned by revision until it tags Swift releases: modules use its interface and read models directly (`BurrowCore`), tests use its in-memory fake (`BurrowFake`).
- GRDB.swift (MIT) for each module's local SQLite tables, the same store Burrow uses, so the app has one database library; on Linux it builds against the system SQLite, so CI and the devcontainer install `libsqlite3-dev`.

## Modules and Burrow

- Each module takes an injected `DatabaseWriter`, runs its own `DatabaseMigrator` with ids prefixed by the module (`library.v1`, `install.v1`) and touches only its own tables; the assembly decides where the files go and tests pass an in-memory `DatabaseQueue`.
- A module's local tables are the truth on the device. Personal records it writes go into its own outbox table in the same transaction (`RecordOutbox`, target `PotooBurrow`) and are handed to Burrow's `AppData` in order once Burrow exists, because the library and installs work before the player creates an online identity. Burrow's merged values come back into the table only for keys with nothing pending in the outbox, so the table converges on Burrow's winner without losing a write Burrow hasn't seen.
- `PotooBurrow` is the one place that maps the app's data kinds to Burrow's (`KindDescriptor(_:)`, `LatestRecords(K.self)`, `RecordSet`, `GrowingSet`, `PerDeviceRecords`, `StatusKind`, `AppData.register(DataKinds.all)`). Modules import the Burrow types they use by name (`import struct BurrowCore.AppData`), since both packages declare `PersonID` and `DeviceID`.

## Library and install

- Removing a game from the library doesn't delete its installs; the app layer's "remove game" calls both, so a library sync arriving late on a new device never deletes files.
- Installs live under `AppStorage.folder(.installs)`: on Apple systems Library/Application Support/Installs, excluded from backup (every byte can be fetched again; Documents is user-visible and backed up, Caches is purged under storage pressure and not kept across updates, per Apple's TN2285). Nothing stores an absolute path, because the container path changes with every iOS app update; URLs are rebuilt from the root on each read.
- Chunks are stored once by digest (`chunks/`), downloads land in `partial/` and join the store only after the client verifies them, and the engine runtime lays each build out in its own folder (`builds/<request>`), placed in `partial/` first and renamed. File names are the id's UTF-8 bytes in hex, so any id fits and none collide on a case-insensitive volume.
- Switching to a new build is one transaction over the install record; no file moves. Current and fallback share every unchanged chunk, so an update needs room only for chunks whose digest changed.
- The fallback is the last build that reached a first frame, never a build that hasn't: a second update arriving before the first ever played keeps the build known to work.
- A failed first launch rolls back by itself and records `firstLaunchFailed` on the game; the play choice that made the failed build stays the device's cursor, so it isn't requested again until the player asks.
- The installer follows the library through a cursor (the play choice it last acted on, stored per game), not through events alone, so a choice changed while the app was closed is noticed and a cancelled or failed one isn't retried by itself.
- Files are deleted only at points where no session can be using them: startup, after a first launch ends, a rollback, a deletion or a reclaim. Downloads of builds on record are kept too, so a repair or verify never loses its download to a cleanup.
- A build whose files went missing (a restore to a new device brings the records, not the excluded files) is repaired in place under its own request: the missing chunks are fetched again and the layout redone, so the chunks still there are reused. Until then its launch reason is `damagedFile`.
- The space check counts the missing chunks' sizes minus what is already downloaded, the code chunk again for its layout, and a fixed reserve of 512 MiB so the device never fills to the last byte. What can be reclaimed counts a build's layout the same way, never by measuring its folder: the runtime clones data chunks into it, and a clone looks as big as a copy while sharing the chunk's blocks.
- A build whose signature ends within three days isn't switched to; an installed one past its expiry can't launch (`signatureExpired`), ahead of asking the runtime.
## Engine runtime (nxnative)

- One runtime type for both platforms; only how a game starts differs (a child process on Mac, a loaded framework on iOS), so session folders, events, evidence and outcomes are written once.
- Each session has its own folder, written before the game starts: the plan's facts, the engine's `DM_EVENTS` file, a heartbeat and the exit status. Evidence leaves only on `forget`, so the play module's insert-then-forget settles a session once whatever dies in between.
- The game holds a locked file as its standard input, so the lock lasts exactly as long as the game, through a Potoo crash on Mac and without pid reuse; a session whose lock is still held is running, never unsettled.
- On Mac `ended` comes when the launcher exits, after its post-exit save send, so a new start never meets the save store still locked by the last one.
- No first frame means the game never booted, whatever the end line says; a quit before the first frame is a plain exit (the player left during preparation), not a failed launch.
- Every play session starts with `DM_SAVE_FIRST_FRAME=1`, `DM_SAVED_CHOICES=0` and `DM_LAUNCHER=0`: the settings module is the one store of choices, and the engine keeps an unconfirmed save pending across sessions by itself.
- Saves, temporary files and console files live under Potoo's own engine folder per title, not nxnative's shared Application Support folder, so a standalone nxnative app of the same game never writes the same save.
- The events file is followed by change signals (a vnode source on Apple systems, inotify on Linux for tests), never a timer; the heartbeat is the one timer, because liveness has no other signal.
- Save reports, unpacking a cloud copy, and snapshots and restores when no game runs use nxnative's own `save_sync.c` and `save_sync_apple.m`, vendored unchanged from the pinned engine commit into the `NxnativeSaveSync` C target (MIT, its licence beside them): one implementation of the save formats and the store lock, never a second one in Swift, and no game framework loaded just to ask, since a framework's host registers itself on load.
- A running game's saves come from the engine's own per-commit clones (`DM_SAVE_SNAPSHOTS`, in the session folder): the host keeps the save store locked while it runs, so a copy from outside could catch a half-written commit. A commit is reported once its snapshot and hash exist.
- While `<save>.pending` exists (a session ended before its first frame), the save report shows the save that file names as local: the engine puts it back only at the next mount, and the provisional save in its place would otherwise look like a change to ask about.
- Engine settings are the rows of the build's `launcher.json`, registered per game as `engine.nxnative.<switch>`; a toggle travels as a Boolean and goes back as the row's own on or off value.
- The code chunk of a build is an uncompressed, deterministic ustar archive, written by the build service and unpacked by `place`: a standard any host can write, with stable bytes for chunk reuse.
- On iOS the runtime loads `DmGame.framework` with `dlopen`, puts the game's view controller in a window of its own on the active scene and forwards the scene's lifecycle, so the in-game overlay is simply a window above it. The session ends at the framework's end line, since the process ends with the game; `stop` stays allowed after the end, because after a lost GPU the app still has to end the process.
- On Mac the in-game overlay is Potoo's own window: taking focus takes keyboard and controller input from the game, so `overlay` sends nothing to the game process.

## Testing

- Swift Testing (`@Test`, `#expect`, `#require`, parameterized arguments), part of the toolchain; no XCTest.
- `PotooFakes` holds an in-memory fake of every protocol and module, wired by `FakeDevice` the way startup wires real parts, plus `FakeScenario.standard()` for previews. A `FakeWorld` stands in for the network between fake devices and the build host; everything passing through it is encoded with the real data kinds.
- Fake-world suites run under a one-minute time limit, so a hang fails with the test's name instead of stalling CI. A time limit works by cancelling, so every wait in the fakes ends when its waiter is cancelled (`valueUnlessCancelled` instead of a task's `value`; a public join request is withdrawn). CI keeps the test runner's event log as an artifact, so a run that times out still shows which test started and never ended.
- Flow tests poll a condition with a deadline only where a fake reacts in the background (an installer following the library); everything else is awaited directly.

## Repository

- CI runs package build and tests on Linux in the official `swift:6.4-noble` image on every pull request that changes package sources or the workflow. The macOS job (tests on macOS, a build for iOS) runs on `main` and on manual runs only, since macOS minutes cost ten times as much and most breakage shows on Linux already.
- The devcontainer uses the same image; there is no `devcontainers/swift` image.
