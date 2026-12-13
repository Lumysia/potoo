# Queue

Known leftovers, each with what would close it.

- The capture flow (a host asks a device for a capture session) has protocol support (`CaptureRequest`, `CaptureResult`, `SessionPlan.Purpose.capture`, `BuildServiceClient.captureRequests`) but no flow test on fakes yet; add one when the engine branch's capture start lands.
- `FakeWorld` delivers statuses to everyone and stores records under one key per kind without applying merge rules or readers, so fakes can't catch a kind registered with the wrong rule; Burrow's own fake can, once modules run on it.
- Build hosts are Burrow friends, so friends-visible statuses, all-friends rooms and achievement shares reach them too, and `HostStatus.jobs` shows other people's request ids to everyone allowed on the host. The app should filter hosts out of friend surfaces and the host should list only a reader's own requests.
- `ReplayLog` keeps a buffer per subscriber without a bound; a stream that stops being read holds elements until the log finishes.
