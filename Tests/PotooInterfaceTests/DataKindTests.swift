import Foundation
import PotooInterface
import Testing

struct DataKindTests {
    static let when = Date(timeIntervalSince1970: 1_800_000_000.123)
    static let device = DeviceInfo(id: "device-a", deviceClass: .iPad, os: OSVersion(26, 1), gpuFamily: "apple9")
    static let manifest = BuildManifest(title: "0100aaaa00010000", engine: "nxnative", engineCommit: "abc123", target: BuildTarget(platform: .iOS, minimumOS: OSVersion(26)), base: "sha256:01", update: "sha256:02", dlc: ["sha256:04", "sha256:03"], codeMods: ["sha256:05"], options: ["build.language": .string("fr")])
    static let artifact = ArtifactManifest(engine: "nxnative", engineCommit: "abc123", title: "0100aaaa00010000", gameBuild: "b1", buildKey: "sha256:ff", chunks: [Chunk(role: .code, digest: "file:1", size: 10), Chunk(role: .pipelines, digest: "file:2", size: 20, variant: "apple9")], signatureExpires: when, engineData: Data([1, 2, 3]))
    static let seats = SeatTable(room: "room-1", version: 3, seats: [Seat(number: 1, person: "p1", device: "d1", userSlot: .primary, accounts: [OnlineAccount(service: .npln, id: "a1"), OnlineAccount(service: .npln, id: "a2")])])
    static let commit = SaveCommit(slot: .primary, number: 4, digest: "sha256:aa", at: when)
    static let setting = SettingDefinition(id: "mod.e1.variant", kind: .choice([SettingOption(value: .string("night"), title: LocalizedText(["en": "Night", "fr": "Nuit"]))]), title: "Variant", group: "Look", defaultValue: Varying(.string("night"), exceptions: [.iPhone: .string("day")]), delivery: .engine)
    static let progress = BuildProgress(job: "job-1", requests: ["r1"], step: BuildStep(name: "shaders", reused: false, rerunReason: "toolchain"), stepIndex: 2, stepCount: 5, progress: WorkProgress(done: 3, total: nil), elapsed: .milliseconds(1500))

    static let samples: [any DataKind] = [
        HostCatalog(games: [HostGame(title: "0100aaaa00010000", name: "Made-up Game", base: "sha256:01", versions: [HostGame.Version(update: nil, label: "1.0")], dlc: [HostGame.Content(digest: "sha256:03", name: "Extra")])], engine: "nxnative", engineCommit: "abc123", targets: [BuildTarget(platform: .macOS, minimumOS: OSVersion(26))], settings: [setting], published: when),
        BuildRequest(id: "r1", manifest: manifest, device: device, heldChunks: ["file:1"]),
        BuildCancel(request: "r1"),
        BuildAccepted(request: "r1", job: "job-1", steps: [BuildStep(name: "unpack", reused: true)], joinedRunningJob: true),
        BuildChunkReady(request: "r1", chunk: Chunk(role: .gameData, digest: "file:3", size: 30)),
        BuildFinished(request: "r1", result: .built(artifact)),
        BuildFinished(request: "r2", result: .failed(step: "link", logTail: ["ld: error"], reason: Reason("link-failed", ["code": "1"]))),
        HeldChunks(device: "device-a", chunks: ["file:1", "file:2"]),
        CaptureRequest(id: "c1", request: "r1", artifact: artifact),
        CaptureResult(capture: "c1", files: ["file:9"]),
        HostStatus(engine: "nxnative", engineCommit: "abc123", targets: [BuildTarget(platform: .iOS, minimumOS: OSVersion(26))], freeBytes: 1 << 40, queued: 1, jobs: [progress]),
        RoomInvite(room: "room-1", ticket: Data([9, 8, 7]), title: "0100aaaa00010000", gameName: "Made-up Game", compatibility: RoomCompatibility(engineCommit: "abc123", gameBuild: "b1", gameplayMods: "sha256:mm"), expires: when, state: .open(players: 1, capacity: 4)),
        PlayingStatus(title: "0100aaaa00010000", gameName: "Made-up Game", since: when, room: "room-1", joinable: true, ticket: Data([1])),
        AchievementShare(title: "0100aaaa00010000", gameName: "Made-up Game", achievement: "first", name: "First Steps", unlocked: when),
        WorkshopEntry(id: "e1", version: 2, kind: .resourceMod, author: "p2", name: "Night Sky", summary: "Darker nights", games: ["0100aaaa00010000"], builds: ["b1"], dependencies: ["e0"], files: ["file:7"], buildingAllowed: false, settings: [setting], published: when),
        LibraryEntry(title: "0100aaaa00010000", name: "Made-up Game", host: "host", added: when),
        CollectionMembership(collection: CollectionMembership.favorites, title: "0100aaaa00010000"),
        PlayChoice(title: "0100aaaa00010000", host: "host", base: "sha256:01", update: "sha256:02", dlc: ["sha256:03"], mods: [ModSelection(entry: "e1", version: 2, kind: .codePatch, files: ["file:7"])], chosen: when),
        InstallIntent(device: "device-a", title: "0100aaaa00010000", wanted: true, at: when),
        PlayRecord(session: "s1", title: "0100aaaa00010000", device: "device-a", gameBuild: "b1", started: when, playable: when.addingTimeInterval(5), ended: when.addingTimeInterval(65), outcome: .crashed(Reason("signal", ["number": "11"])), lastSave: commit),
        SettingChoice(setting: "engine.fake.frame-rate", title: "0100aaaa00010000", layer: .deviceClass, deviceClass: .iPad, value: .int(60)),
        AchievementUnlock(title: "0100aaaa00010000", achievement: "first", unlocked: when, gameBuild: "b1"),
        WorkshopSubscription(entry: "e1"),
    ]

    @Test func everyKindHasASample() throws {
        let sampled = Set(Self.samples.map { type(of: $0).descriptor.name })
        #expect(sampled == Set(DataKinds.all.map { $0.descriptor.name }))
    }

    @Test(arguments: samples.indices)
    func roundTrip(_ index: Int) throws {
        let sample = Self.samples[index]
        let descriptor = type(of: sample).descriptor
        let decoded = try DataKinds.registry().decode(kind: descriptor.name, version: descriptor.version, data: try sample.encoded())
        #expect(AnyHashable(decoded) == AnyHashable(sample))
    }

    @Test func newerVersionsAndUnknownKindsNeedANewerApp() throws {
        let registry = try DataKinds.registry()
        let data = try BuildCancel(request: "r1").encoded()
        #expect(throws: Reason.needsNewerApp) { try registry.decode(kind: BuildCancel.descriptor.name, version: BuildCancel.descriptor.version + 1, data: data) }
        #expect(throws: Reason.needsNewerApp) { try registry.decode(kind: "potoo.from-the-future", version: 1, data: data) }
    }

    @Test func oversizedPayloadsAreRefused() {
        let huge = HeldChunks(device: "d", chunks: (0..<20_000).map { Digest("sha256:\($0)") })
        #expect(throws: Reason.self) { try huge.encoded() }
    }

    @Test func manifestIdentityIgnoresDLCOrder() throws {
        var reordered = Self.manifest
        reordered = BuildManifest(title: reordered.title, engine: reordered.engine, engineCommit: reordered.engineCommit, target: reordered.target, base: reordered.base, update: reordered.update, dlc: ["sha256:03", "sha256:04", "sha256:03"], codeMods: reordered.codeMods, options: reordered.options)
        #expect(try reordered.canonicalBytes() == Self.manifest.canonicalBytes())
    }

    @Test func idsAreStringsOnTheWire() throws {
        let data = try Wire.encode(["engine.fake.frame-rate": SettingValue.int(60)] as [SettingID: SettingValue])
        #expect(String(decoding: data, as: UTF8.self) == #"{"engine.fake.frame-rate":{"int":60}}"#)
    }
}
