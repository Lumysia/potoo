# Queue

Known leftovers, each with what would close it.

- The capture flow (a host asks a device for a capture session) has protocol support (`CaptureRequest`, `CaptureResult`, `SessionPlan.Purpose.capture`, `BuildServiceClient.captureRequests`) but no flow test on fakes yet; add one when the engine branch's capture start lands.
- `FakeWorld` delivers statuses to everyone and stores records under one key per kind without applying merge rules or readers, so fakes can't catch a kind registered with the wrong rule; Burrow's own fake can, once modules run on it.
- Build hosts are Burrow friends, so friends-visible statuses, all-friends rooms and achievement shares reach them too, and `HostStatus.jobs` shows other people's request ids to everyone allowed on the host. The app should filter hosts out of friend surfaces and the host should list only a reader's own requests.
- `ReplayLog` keeps a buffer per subscriber without a bound; a stream that stops being read holds elements until the log finishes.
- The nxnative runtime's save calls (`saveReport`, `exportCloudSave`, `snapshotSave`, `restoreSave`) throw `unsupported` until the engine reports each commit's save hash and offers a consistent snapshot: the host keeps the save store locked for its whole life and the iOS framework exports no save calls. Asked on the engine branch; `SaveCommit` events are dropped until a commit line carries a hash.
- The nxnative runtime still lacks `place` (the artifact's engine data and chunk layout, agreed with the build service), `settings` (rows of the build's `launcher.json`, with each toggle's on and off values), `onlineAccounts` and the room commands (`packet`, `seats`); capabilities are a fixed Mac list until the artifact says what each build has.
- A Mac game outlives a Potoo crash and is left out of `unsettledSessions` while it runs, but the play module has no way to re-adopt it; it settles at the next start after the game ends.
