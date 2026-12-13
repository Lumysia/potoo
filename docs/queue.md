# Queue

Known leftovers, each with what would close it.

- The capture flow (a host asks a device for a capture session) has protocol support (`CaptureRequest`, `CaptureResult`, `SessionPlan.Purpose.capture`, `BuildServiceClient.captureRequests`) but no flow test on fakes yet; add one when the engine branch's capture start lands.
- `FakeWorld` delivers statuses to everyone and stores records under one key per kind without applying merge rules or readers, so fakes can't catch a kind registered with the wrong rule; Burrow's own fake can, once modules run on it.
- Build hosts are Burrow friends, so friends-visible statuses, all-friends rooms and achievement shares reach them too, and `HostStatus.jobs` shows other people's request ids to everyone allowed on the host. The app should filter hosts out of friend surfaces and the host should list only a reader's own requests.
- `ReplayLog` keeps a buffer per subscriber without a bound; a stream that stops being read holds elements until the log finishes.
- Per-commit snapshots need the engine's `DM_SAVE_SNAPSHOTS` (promised on the engine branch, not landed): until then a running game reports no `saveCommitted` and `snapshotSave` while it runs throws `busy`. While it runs, `snapshotSave` copies the slot's latest snapshot; it should take the commit number once the interface does.
- The nxnative runtime still lacks `onlineAccounts` and the room commands (`packet`, `seats`); capabilities are a fixed Mac list until the artifact says what each build has.
- A Mac game outlives a Potoo crash and is left out of `unsettledSessions` while it runs, but the play module has no way to re-adopt it; it settles at the next start after the game ends.
- The iOS framework's touch-controls menu button still opens the engine's own menu: replacing it with the app's panel (`dm_game_set_menu_handler`) needs a way for the runtime to tell the app, which the interface doesn't have yet.
