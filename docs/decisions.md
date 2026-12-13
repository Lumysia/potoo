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
- `ReplayLog` (own) for streams a late subscriber must not miss the start of: a live session's lifecycle and a build request's updates. Elements marked non-replayable (packets) go only to current subscribers.
- `Mutex` from the standard library's Synchronization module ([SE-0433](https://github.com/swiftlang/swift-evolution/blob/main/proposals/0433-mutex.md)) for the few synchronous shared structures (registries, hubs): available on Linux and every supported OS, no lock dependency.
- Every protocol operation throws `Reason` with typed throws, so "one reason from one place" is checked by the compiler; `Reason(error)` maps cancellation and foreign errors at the edges.
- Protocols require `Sendable` and declare async operations, so actors, structs and fakes all conform the same way.

## Interface package

- `PotooInterface` has no dependencies. Burrow's interface is used directly by the modules and the app layer; the interface package only defines the app's own data kinds, so it builds and tests without Burrow.
- One generic `Identifier<Tag>` for every id (titles, people, devices, sessions, digests, settings): a string on the wire, distinct types at compile time, one implementation.
- `Digest` is an opaque `algorithm:value` string. Artifact chunks and workshop files use Burrow's file id, so outputs registered in place in Burrow are matched without a second hash.
- Data kinds name Burrow's categories and merge rules with Burrow's own names (`record`, `message`, `status`; `latestPerKey`, `addRemoveSet`, `growOnlySet`, `perDevice`, `maximum`; readers `own`, `ownAndFriends`), so startup registers each kind with a one-to-one mapping. `DataKinds.all` is the one list of kinds.
- Wire format: JSON with sorted keys, millisecond dates and base64 data, through Foundation's coders. Equal values give equal bytes (manifest identity hashes them), logs and tests can read it, and it needs no code generation. Passed on Protocol Buffers (a dependency and codegen for what Codable already does) and CBOR (third-party coders).
- A kind decodes every format version up to its own; a newer version or an unknown kind is `Reason.needsNewerApp`, which cards show instead of content.
- One generic `Registry` behind engines, data kinds, workshop kinds and achievement rule sources, so every extension point registers the same way.
- Setting layer resolution (`SettingDefinition.resolve`) lives with the definition format, because the order of layers is part of what a definition means; storing only values that differ from the layer below is the settings module's job.

## Testing

- Swift Testing (`@Test`, `#expect`, `#require`, parameterized arguments), part of the toolchain; no XCTest.
- `PotooFakes` holds an in-memory fake of every protocol and module, wired by `FakeDevice` the way startup wires real parts, plus `FakeScenario.standard()` for previews. A `FakeWorld` stands in for the network between fake devices and the build host; everything passing through it is encoded with the real data kinds.
- Flow tests poll a condition with a deadline only where a fake reacts in the background (an installer following the library); everything else is awaited directly.

## Repository

- CI runs package build and tests on Linux in the official `swift:6.4-noble` image on every pull request that changes package sources or the workflow. The macOS job (tests on macOS, a build for iOS) runs on `main` and on manual runs only, since macOS minutes cost ten times as much and most breakage shows on Linux already.
- The devcontainer uses the same image; there is no `devcontainers/swift` image.
