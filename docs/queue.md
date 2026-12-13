# Queue

Known leftovers, each with what would close it.

- The capture flow (a host asks a device for a capture session) has protocol support (`CaptureRequest`, `CaptureResult`, `SessionPlan.Purpose.capture`, `BuildServiceClient.captureRequests`) but no flow test on fakes yet; add one when the engine branch's capture start lands.
- `FakeWorld` delivers statuses to everyone and stores records under one key per kind without applying merge rules or readers, so fakes can't catch a kind registered with the wrong rule; Burrow's own fake can, once modules run on it.
- Build hosts are Burrow friends, so friends-visible statuses, and all-friends rooms reach them too, and `HostStatus.jobs` shows other people's request ids to everyone allowed on the host. The app should filter hosts out of friend surfaces and the host should list only a reader's own requests.
- `ReplayLog` keeps a buffer per subscriber without a bound, and leaving packets out of replay doesn't limit a slow live reader; a stream that stops being read holds elements until the log finishes. Bound the live buffer (dropping the oldest packets) once a real session shows how far readers fall behind.
- The installer doesn't start fetching a chunk when the host announces it early (`BuildUpdate.chunkReady`); it waits for the whole build. Prefetching the game data image would overlap the longest download with the build.
- Build-affecting settings (`SettingDelivery.build`) aren't put into the manifest yet; the installer needs the settings module's resolved values to fill `BuildManifest.options`.
- `RecordOutbox.pump` deletes a row after Burrow took it; a crash between the two resends the write, which for a latest-per-key record can replace a newer value from another device. Rare; closing it needs Burrow to take a caller-supplied write id.
- `Reclaimable.lastPlayed` is always nil from the installer; the app layer fills it from play records when it lists what can go.
- The real `AppStorage.availableBytes` should report `volumeAvailableCapacityForImportantUsage`, and the real build client must turn URLs under the installs root into Burrow `FileLocation(root:path:)` with the root registered in `BurrowConfiguration.fileRoots`, so Burrow's file index survives app updates.
- The install flow has run only on fakes; one real run on a device against the first real build host is still to do.
- `UserSlot` fixes eight slots with only slot 1 synced, which is the console engine's profile model; an engine with other profiles needs slots described by the runtime.
- `FakeDevice` binds the saves fake to one concrete engine runtime while launches go through the registry. A second fake runtime with different save bytes for the same title would show whether both paths pick the same engine.
- A pre-frame kill can't be told apart from a crash the system reported only through the kill, so it never rolls back; if real crash reports show first launches dying that way, the runtime could record a crash marker the next start reads.
- The installer's restart tests reopen over the same in-memory database and fake files; a test that interrupts a real partial write and a staged layout, restarts from disk and checks the exact resumed bytes, launchable files and kept request ids, including a restore onto a different device id and GPU family, is still to write.
- `ICloudSaveCloud` has only been compiled, never run: needs one pass on a device signed with the app's iCloud container (folder created, files downloaded, lineage appended, a change reported, the account marker read alike on two devices).
- `SettingsStore.register` can't throw, so a failed write of a registration is dropped silently; make it throw once a caller can do something with the error.
- Snapshot retention (30 commits and 10 others per slot) is a guess; check it against real save sizes.
- The old-data converter plans but doesn't write yet: writing waits for the engine runtime's save, account and setting layouts, and the real run needs the app on each device; delete the converter after that run.
- Per-commit snapshots need the engine's `DM_SAVE_SNAPSHOTS` (Lumysia/nxnative#20, in review): until the pinned engine has it, a running game reports no `saveCommitted`, so `snapshotSave` finds no commit. A commit that leaves an empty save (the engine's hash is empty) is not reported. 
- The nxnative runtime still lacks `onlineAccounts` and the room commands (`packet`, `seats`); `onlineRooms` joins the capabilities with them.
- The iOS framework's touch-controls menu button still opens the engine's own menu: replacing it with the app's panel (`dm_game_set_menu_handler`) needs a way for the runtime to tell the app, which the interface doesn't have yet.
- Old data conversion has no way yet to hand the old console id to the runtime (it lives in the engine folder's `device-uid`); add a runtime call when the converter needs it.
- The engine runtime has run only against a fake launcher and in CI; `RealGameTests` (macOS, `POTOO_REAL_GAME=<placed build folder>`) runs a real game to a quit, a crash and a kill, and is still to be run on a Mac, then the iOS starter on a real iPhone.
- nx2potoo reads whether a step reused its result only from nxnative's free-text stage summary, so `BuildStep.reused` is nil for every real step. nxnative's `stage_end` event could carry `reused` and the input that changed; then the host fills reuse and rerun reasons from it.
- nx2potoo delivers chunks only when the whole build ends: nxnative's progress events don't say which file a finished stage made, so the game data image can't be sent early yet.
- nx2potoo's archive jobs have run only against the test engine; a real metal-tt archive through the host is still to measure. A Mac app keeps its pipeline archive inside the bundle, so Mac builds get none per GPU yet (nxnative would need to put it beside the app as it does the shaders).
- The host answers anyone who sends a request; an allow list of people comes with the Burrow transport.
- The engine runtime's per-game pipeline caches aren't offered to the installer's space plan yet: it needs a way to ask their size and clear them (an interface addition), and deleting a game should clear its cache.
- `StartCopies` reads the engine's start-copy folders (`<save>-backups/<date> start`, `.hash`) itself because `start_copy_with` is static in `save_sync.c`; once the engine exports it, call that instead.
- `potoo-convert prepare` (download evicted cloud files, check save volumes are mounted) has only been compiled on macOS; its first run is the real conversion day, from a Terminal window in the logged-in session (over SSH the FileProvider service isn't reachable).
