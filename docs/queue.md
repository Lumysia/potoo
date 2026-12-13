# Queue

Known leftovers, each with what would close it.

- The capture flow (a host asks a device for a capture session) has protocol support (`CaptureRequest`, `CaptureResult`, `SessionPlan.Purpose.capture`, `BuildServiceClient.captureRequests`) but no flow test on fakes yet; add one when the engine branch's capture start lands.
- The CI has no macOS job; add one that builds the Apple-only targets with the first of them.
