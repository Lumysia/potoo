@testable import EngineStandIns
import Foundation
@testable import PotooGameApps
import PotooInterface
import PotooNxnative
import PotooTestSupport
import Synchronization
import Testing
@testable import PotooMacNative

private extension MacNativeStandIn {
    func plan(_ steps: String, starts: [SavePart: SaveStart]) throws -> SessionPlan {
        let cloud = SaveCloudPlace(folder: root, people: [.primary: "ana"], device: SaveCloudPlace.Device(owner: "ana", folder: root))
        return try plan(steps, saves: SavePlan(starts: starts, cloud: cloud))
    }

    func play(_ plan: SessionPlan, during event: (EngineEvent, any EngineSession) async throws -> Void = { _, _ in }) async throws -> [EngineEvent] {
        try await play(plan, on: runtime(saves: saves), during: event)
    }

    func runtime(quiet: TimeInterval = 0.1) -> GameAppRuntime { runtime(saves: saves, quiet: quiet) }
}

@Suite(.serialized, .timeLimit(.minutes(1))) struct MacNativeRuntimeTests {
    private let mine = SavePart.player(.primary)

    @Test func theGameGetsAHomeOfItsOwnThatSendsNothing() async throws {
        let port = try MacNativeStandIn()
        defer { port.remove() }
        _ = try await port.play(port.plan("frame exit:0"))
        let environment = try #require(port.read("env"))
        #expect(environment.contains("HOME=\(port.home.url.path)\n"))
        #expect(environment.contains("TOTK_CLOUD_SAVE_DIR=0\n"))
        let screenshots = port.root.appendingPathComponent("Pictures/Potoo")
        #expect(environment.contains("TOTK_SCREENSHOT_DIR=\(screenshots.path)\n"))
        #expect(FileManager.default.fileExists(atPath: screenshots.path), "a port doesn't make the folder, and loses the picture")
        #expect(try String(contentsOf: port.home.data.appendingPathComponent(".shader-list-contribution.txt.upload"), encoding: .utf8) == "off\n")
        for name in MacNativeHome.sendsNothing { #expect(FileManager.default.fileExists(atPath: port.home.shared.appendingPathComponent(name).path)) }
        #expect(try String(contentsOf: port.home.profile.appendingPathComponent("users.txt"), encoding: .utf8) == "*\(ShelfOfSaves.users[.primary]!)\tAna\n")
    }

    @Test func aSaveFromBeforeTheFirstFrameIsNotKept() async throws {
        let port = try MacNativeStandIn()
        defer { port.remove() }
        port.saves.shelf.withLock { $0.here[mine] = "day1" }
        let events = try await port.play(port.plan("save:broken exit:3"))
        #expect(events.commits.isEmpty)
        guard case .launchFailed? = events.outcome else { Issue.record("\(String(describing: events.outcome))"); return }
        #expect(port.saves.here[mine] == "day1")
        _ = try await port.play(port.plan("frame exit:0"))
        #expect(port.read("loaded") == "day1")
        #expect(ShelfOfSaves.text(in: port.home.previous.appendingPathComponent(ShelfOfSaves.users[.primary]!)) == "broken")
    }

    @Test func aSaveCutShortByACrashDoesNotReplaceTheOneBefore() async throws {
        let port = try MacNativeStandIn()
        defer { port.remove() }
        port.saves.shelf.withLock { $0.here[mine] = "day1" }
        let events = try await port.play(port.plan("frame save:half kill"), on: port.runtime(quiet: 3600))
        #expect(events.commits.isEmpty)
        #expect(events.outcome == .killed)
        #expect(port.saves.here[mine] == "day1")
    }

    @Test func aDeadGamesSaveIsNotTakenForAFinishedOne() async throws {
        let port = try MacNativeStandIn()
        defer { port.remove() }
        port.saves.shelf.withLock { $0.here[mine] = "day1" }
        try port.home.prepare()
        let user = ShelfOfSaves.users[.primary]!, live = port.home.saves.appendingPathComponent(user, isDirectory: true), file = live.appendingPathComponent(ShelfOfSaves.file)
        try FileManager.default.createDirectory(at: live, withIntermediateDirectories: true)
        try Data("day1".utf8).write(to: file)
        let facts = SessionFacts(session: "session-1", title: MacNativeStandIn.title, gameBuild: "lantern-1", buildRequest: "request-1", commitBase: 0, created: Date())
        let folder = try SessionFolder.create(facts, in: port.places.appendingPathComponent("sessions"))
        let pace = SessionPace(look: .milliseconds(1), quiet: 60, beat: 60, assumedShown: 0)
        let session = GameAppSession(facts, engine: .macNative, folder: folder, home: port.home, record: PlayRecord(home: "", saves: [PlayedSave(part: mine, folder: user, start: "day1", isSent: false)]), saves: port.saves, cloud: nil, pace: pace)

        let written = Date(timeIntervalSinceNow: -3600), asked = Mutex(0)
        try Data("half".utf8).write(to: file)
        try FileManager.default.setAttributes([.modificationDate: written], ofItemAtPath: file.path)
        await session.play(PlayedGame(pid: .max) {
            asked.withLock { $0 += 1 }
            return false
        })
        try await eventually {
            let commits = await session.evidence().commits
            return !commits.isEmpty || asked.withLock { $0 } > 2
        }
        await session.finish(ExitRecord(kind: .signalled, status: 9, at: written.addingTimeInterval(1)))
        #expect(await session.evidence().commits.isEmpty)
        #expect(port.saves.here[mine] == "day1")
    }

    @Test func aFollowedGamesCrashDoesNotReplaceTheSaveEither() async throws {
        let port = try MacNativeStandIn()
        defer { port.remove() }
        port.saves.shelf.withLock { $0.here[mine] = "day1" }
        var first: GameAppRuntime? = port.runtime(quiet: 3600)
        _ = try await first?.start(port.plan("frame go:next save:half kill"))
        weak let gone = first
        first = nil
        try await eventually { gone == nil }
        let second = port.runtime(quiet: 3600)
        let found = try #require(await second.runningSessions().first)
        port.go("next")
        var events: [EngineEvent] = []
        for await event in found.session.events() { events.append(event) }
        #expect(events.commits.isEmpty)
        #expect(events.outcome == .killed)
        #expect(port.saves.here[mine] == "day1")
    }

    @Test func theCloudSaveIsTakenAndReplacedOnlyByTheSavesMadeOverIt() async throws {
        let port = try MacNativeStandIn()
        defer { port.remove() }
        port.saves.shelf.withLock { $0.here[mine] = "old"; $0.cloud[mine] = "elsewhere" }
        _ = try await port.play(port.plan("frame save:on exit:0", starts: [mine: SaveStart(choice: .cloud, against: "elsewhere")]))
        #expect(port.read("loaded") == "elsewhere")
        #expect(port.saves.cloud[mine] == "on")

        port.saves.shelf.withLock { $0.cloud[mine] = "newer" }
        await #expect(throws: Reason.cloudChanged) { try await port.play(port.plan("frame exit:0", starts: [mine: SaveStart(choice: .local, against: "on")])) }
        _ = try await port.play(port.plan("frame save:alone exit:0", starts: [mine: SaveStart(choice: .offline)]))
        #expect(port.saves.cloud[mine] == "newer")
        #expect(port.saves.here[mine] == "alone")
    }

    @Test func aSaveMadeWhileNobodyWatchedIsFoundLater() async throws {
        let port = try MacNativeStandIn()
        defer { port.remove() }
        let runtime = port.runtime()
        let plan = try port.plan("frame save:day2 exit:0")
        _ = try await port.play(plan, on: runtime)
        let folder = SessionFolder(url: port.places.appendingPathComponent("sessions/\(plan.id.rawValue)"))
        try FileManager.default.removeItem(at: folder.closed)
        try Data("day3".utf8).write(to: port.home.saves.appendingPathComponent(ShelfOfSaves.users[.primary]!).appendingPathComponent(ShelfOfSaves.file))
        let evidence = try #require(await port.runtime().unsettledSessions().first)
        #expect(evidence.commits.map(\.digest) == ["day2", "day3"])
        #expect(evidence.outcome == .exited)
        #expect(port.saves.here[mine] == "day3")
        let copy = port.root.appendingPathComponent("copy")
        try await runtime.snapshotSave(of: MacNativeStandIn.title, part: mine, commit: 1, to: copy)
        #expect(ShelfOfSaves.text(in: SaveCopy.save(in: copy)) == "day2")
        await runtime.forget(plan.id)
        #expect(await runtime.unsettledSessions().isEmpty)
    }

    @Test func anotherPlayersSaveWaitsForWhatTheLastGameSaved() async throws {
        let port = try MacNativeStandIn()
        defer { port.remove() }
        let runtime = port.runtime(), plan = try port.plan("frame save:day2 go:next exit:0")
        _ = try await port.play(plan, on: runtime, during: { event, _ in
            guard case .saveCommitted = event else { return }
            try await runtime.holdDeviceSave(of: MacNativeStandIn.title, for: "ana", first: "ana")
            await #expect(throws: Reason.busy) { try await runtime.holdDeviceSave(of: MacNativeStandIn.title, for: "bo", first: "ana") }
            port.go("next")
        })
        try FileManager.default.removeItem(at: SessionFolder(url: port.places.appendingPathComponent("sessions/\(plan.id.rawValue)")).closed)
        try Data("day3".utf8).write(to: port.home.saves.appendingPathComponent(ShelfOfSaves.users[.primary]!).appendingPathComponent(ShelfOfSaves.file))
        try await port.runtime().holdDeviceSave(of: MacNativeStandIn.title, for: "bo", first: "ana")
        #expect(port.saves.shelf.withLock { $0.parked.map { $0[mine] } } == ["day3"])
    }

    @Test func aPortThatWouldMixTwoSavesIsNotStarted() async throws {
        let mac = DeviceInfo(id: "mac", deviceClass: .mac, os: OSVersion(27), gpuArchitecture: "applegpu_g15s")
        for apart in [false, true] {
            let port = try MacNativeStandIn(root: FileManager.default.temporaryDirectory.appendingPathComponent("potoo-ports-\(UUID().uuidString)", isDirectory: true), kinds: [.player, .device], separatesDeviceSave: apart)
            defer { port.remove() }
            #expect(await port.runtime().launchBlocker(of: port.build, on: mac)?.code == (apart ? nil : Reason.unsupported.code))
        }
    }

    @Test func placingLinksWhatTheStoreHas() async throws {
        let port = try MacNativeStandIn()
        defer { port.remove() }
        let runtime = port.runtime()
        try await runtime.place(port.build)
        #expect(await runtime.sharesStore(port.build))
    }

    @Test func theAccountFileHoldsTheLowHalfFirst() {
        #expect(GamePlayer.bytes(of: "0102030405060708090a0b0c0d0e0f10") == Data([0x10, 0x0f, 0x0e, 0x0d, 0x0c, 0x0b, 0x0a, 9, 8, 7, 6, 5, 4, 3, 2, 1]))
    }
}
