import Foundation
import PotooInterface
import Testing

struct DataKindTests {
    static let when = Date(timeIntervalSince1970: 1_800_000_000.123)
    static let device = DeviceInfo(id: "device-a", deviceClass: .iPad, os: OSVersion(26, 1), gpuArchitecture: "apple9")
    static let manifest = BuildManifest(title: "0100aaaa00010000", engine: "nxnative", engineCommit: "abc123", target: BuildTarget(platform: .iOS, minimumOS: OSVersion(26)), base: "sha256:01", update: "sha256:02", dlc: ["sha256:04", "sha256:03"], codeMods: ["sha256:05"], options: ["build.language": .string("fr")])
    static let artifact = ArtifactManifest(engine: "nxnative", engineCommit: "abc123", title: "0100aaaa00010000", gameBuild: "b1", buildKey: "sha256:ff", chunks: [Chunk(role: .code, digest: "file:1", size: 10), Chunk(role: .pipelines, digest: "file:2", size: 20, variant: "apple9")], signatureExpires: when, engineData: Data([1, 2, 3]))
    static let seats = SeatTable(room: "room-1", version: 3, seats: [Seat(number: 1, person: "p1", device: "d1", userSlot: .primary, accounts: [OnlineAccount(service: .npln, id: "a1"), OnlineAccount(service: .npln, id: "a2")])])
    static let commit = SaveCommit(slot: .primary, number: 4, digest: "sha256:aa", at: when)
    static let setting = SettingDefinition(id: "mod.e1.variant", kind: .choice([SettingOption(value: .string("night"), title: LocalizedText(["en": "Night", "fr": "Nuit"]))]), title: "Variant", group: "Look", defaultValue: Varying(.string("night"), exceptions: [.iPhone: .string("day")]), delivery: .engine)
    static let pass = RoomPass(room: "room-1", ticket: Data([9, 8, 7]), title: "0100aaaa00010000", gameName: "Made-up Game", compatibility: RoomCompatibility(engineCommit: "abc123", gameBuild: "b1", gameplayMods: "sha256:mm"))
    static let progress = BuildProgress(job: "job-1", requests: ["r1"], step: BuildStep(name: "shaders", reused: false, rerunReason: "toolchain"), stepIndex: 2, stepCount: 5, progress: WorkProgress(done: 3, total: nil), elapsed: .milliseconds(1500))

    static let samples: [any DataKind] = [
        HostCatalog(games: [HostGame(title: "0100aaaa00010000", name: "Made-up Game", base: "sha256:01", versions: [HostGame.Version(update: nil, label: "1.0")], dlc: [HostGame.Content(digest: "sha256:03", name: "Extra")])], engine: "nxnative", engineCommit: "abc123", targets: [BuildTarget(platform: .macOS, minimumOS: OSVersion(26))], settings: [setting], published: when),
        BuildRequest(id: "r1", manifest: manifest, device: device, heldChunks: ["file:1"]),
        BuildCancel(request: "r1"),
        BuildAccepted(request: "r1", job: "job-1", steps: [BuildStep(name: "unpack", reused: true)], joinedRunningJob: true),
        BuildChunkReady(request: "r1", chunk: Chunk(role: .gameData, digest: "file:3", size: 30)),
        BuildFinished(request: "r1", result: .built(artifact)),
        BuildFinished(request: "r2", result: .failed(step: "link", logTail: ["ld: error"], reason: Reason.buildFailed.with(["code": "1"]))),
        PipelineReady(request: "r1", chunk: Chunk(role: .pipelines, digest: "sha256:05", size: 512, variant: "applegpu_g17p")),
        PipelineFailed(request: "r2", reason: Reason.buildFailed.with(["step": "metal-tt"])),
        HeldChunks(device: "device-a", chunks: ["file:1", "file:2"]),
        CaptureRequest(id: "c1", request: "r1", artifact: artifact),
        CaptureResult(capture: "c1", files: ["file:9"]),
        HostStatus(engine: "nxnative", engineCommit: "abc123", targets: [BuildTarget(platform: .iOS, minimumOS: OSVersion(26))], freeBytes: 1 << 40, queued: 1, jobs: [progress]),
        RoomInvite(pass: pass, expires: when, state: .open(players: 1, capacity: 4)),
        PlayingStatus(title: "0100aaaa00010000", gameName: "Made-up Game", since: when, room: PlayingStatus.Room(id: "room-1", compatibility: pass.compatibility, players: 2, capacity: 4)),
        AchievementShare(title: "0100aaaa00010000", gameName: "Made-up Game", achievement: "first", name: "First Steps", unlocked: when),
        WorkshopEntry(id: "e1", version: 2, kind: .resourceMod, author: "p2", name: "Night Sky", summary: "Darker nights", games: ["0100aaaa00010000"], builds: ["b1"], dependencies: ["e0"], files: ["file:7"], buildingAllowed: false, settings: [setting], published: when),
        LibraryEntry(title: "0100aaaa00010000", name: "Made-up Game", host: "host", added: when),
        CollectionMembership(collection: CollectionMembership.favorites, title: "0100aaaa00010000"),
        PlayChoice(title: "0100aaaa00010000", host: "host", base: "sha256:01", update: "sha256:02", dlc: ["sha256:03"], mods: [ModSelection(entry: "e1", version: 2, kind: .codePatch, files: ["file:7"])], chosen: when),
        InstallIntent(device: "device-a", title: "0100aaaa00010000", wanted: true, at: when),
        PlayRecord(session: "s1", title: "0100aaaa00010000", device: "device-a", gameBuild: "b1", started: when, playable: when.addingTimeInterval(5), ended: when.addingTimeInterval(65), outcome: .crashed(Reason.unexpected.with(["signal": "11"])), lastSave: commit),
        SettingChoice(setting: "engine.fake.frame-rate", title: "0100aaaa00010000", layer: .deviceClass(.iPad), value: .int(60)),
        AchievementUnlock(title: "0100aaaa00010000", achievement: "first", unlocked: when, gameBuild: "b1"),
        WorkshopSubscription(entry: "e1"),
        LeaderboardScore(id: "0100aaaa00010000/fish/1/4", title: "0100aaaa00010000", board: "fish", gameBuild: "b1", value: 420, achieved: when, commit: 4, clean: false, evidence: ["file:8"]),
        FriendActivity(id: "unlock/first", kind: .unlockedAchievement, title: "0100aaaa00010000", gameName: "Made-up Game", at: when, details: ["achievement": "first"]),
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
        var mutated = Self.manifest
        mutated.dlc = ["sha256:04", "sha256:03", "sha256:04"]
        #expect(try mutated.canonicalBytes() == Self.manifest.canonicalBytes())
        let unsorted = String(decoding: try Self.manifest.canonicalBytes(), as: UTF8.self).replacingOccurrences(of: #"["sha256:03","sha256:04"]"#, with: #"["sha256:04","sha256:03"]"#)
        let decoded = try Wire.decode(BuildManifest.self, from: Data(unsorted.utf8))
        #expect(try decoded.canonicalBytes() == Self.manifest.canonicalBytes())
    }

    @Test(arguments: 0..<2000)
    func datesRoundTripToTheMillisecond(_ seed: Int) throws {
        var generator = SystemRandomNumberGenerator()
        let date = Date(timeIntervalSince1970: Double.random(in: 0..<4_000_000_000, using: &generator))
        let bytes = try Wire.encode(date)
        let decoded = try Wire.decode(Date.self, from: bytes)
        #expect(abs(decoded.timeIntervalSince(date)) <= 0.000501)
        #expect(try Wire.encode(decoded) == bytes)
    }

    @Test func gameplayModsHaveOneDigest() throws {
        #expect(Digest.sha256(of: Data("abc".utf8)) == "sha256:ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
        let fish = ModSelection(entry: "fish", version: 2, kind: "potoo.mod.romfs", files: ["sha256:01"])
        let boats = ModSelection(entry: "boats", version: 1, kind: "potoo.mod.romfs", files: ["sha256:02"])
        #expect(try [ModSelection]().gameplayDigest() == nil)
        #expect(try [fish, boats].gameplayDigest() == [fish, boats].gameplayDigest())
        #expect(try [fish, boats].gameplayDigest() != [boats, fish].gameplayDigest())
    }

    @Test func roomLinksCarryThePass() throws {
        let link = try Self.pass.link()
        #expect(link.scheme == RoomPass.linkScheme)
        #expect(try RoomPass(link: link) == Self.pass)
        #expect(throws: Reason.malformed) { try RoomPass(link: URL(string: "https://example.com/join/x")!) }
    }

    @Test func publicRoomDetailsFitTheDHT() throws {
        let details = PublicRoomDetails(title: "0100aaaa00010000", gameName: String(repeating: "Long Name ", count: 8), compatibility: Self.pass.compatibility, openSeats: 3)
        #expect(try details.encoded().count <= PublicRoomDetails.maximumBytes)
        var huge = details
        huge.gameName = String(repeating: "x", count: 800)
        #expect(throws: Reason.self) { try huge.encoded() }
    }

    @Test func idsAreStringsOnTheWire() throws {
        let data = try Wire.encode(["engine.fake.frame-rate": SettingValue.int(60)] as [SettingID: SettingValue])
        #expect(String(decoding: data, as: UTF8.self) == #"{"engine.fake.frame-rate":{"int":60}}"#)
    }
}
