import Dispatch
@testable import EngineStandIns
import Foundation
import PotooInterface
import PotooTestSupport
import Testing
@testable import PotooKeeping
@testable import PotooNxnative

struct HeldSaves: StandInSaves {
    enum Call { case report, restore, separate }

    let held: Call
    let entered = DispatchSemaphore(value: 0)
    let release = DispatchSemaphore(value: 0)

    private func hold(at call: Call) {
        guard call == held else { return }
        entered.signal()
        release.wait()
    }

    func report(of title: TitleID, part: SavePart, cloud: SaveCloudPlace?) throws(Reason) -> SaveReport {
        hold(at: .report)
        return SaveReport(local: nil, cloud: nil)
    }

    func restore(of title: TitleID, part: SavePart, from source: URL) throws(Reason) -> SaveVersion {
        hold(at: .restore)
        return SaveVersion(digest: "restored", modified: Date())
    }

    func separate(_ title: TitleID, kinds: Set<SaveKind>) throws(Reason) -> JointSave? {
        hold(at: .separate)
        return nil
    }

    func untilHeld() async {
        await withCheckedContinuation { continuation in
            DispatchQueue.global().async {
                entered.wait()
                continuation.resume()
            }
        }
    }
}

private actor Done {
    private(set) var names: Set<String> = []

    func add(_ name: String) { names.insert(name) }
}

@Suite(.serialized, .timeLimit(.minutes(1))) struct SaveAccessTests {
    @Test(arguments: [HeldSaves.Call.restore, .separate]) func aGameStartsOnlyAfterWorkOnItsSaveIsDone(_ call: HeldSaves.Call) async throws {
        let game = try NxnativeStandIn()
        defer { game.remove() }
        let saves = HeldSaves(held: call)
        let runtime = NxnativeStandIn.runtime(at: game.root, saves: saves)
        let build = game.build, folder = game.root
        async let worked: Void = {
            if call == .restore { _ = try await runtime.restoreSave(of: build.title, part: .player(.primary), from: folder) } else { _ = try await runtime.separateSaves(of: build) }
        }()
        await saves.untilHeld()
        let plan = try game.plan("wait")
        async let started = runtime.start(plan)
        try await eventually { runtime.saves.work.waiting(for: build.title) == 1 }
        let startedEarly = await runtime.running[plan.id] != nil
        saves.release.signal()
        #expect(!startedEarly)
        try await worked
        let session = try await started
        #expect(await runtime.running[plan.id] != nil)
        try await session.send(.stop)
        for await _ in session.events() {}
    }

    @Test func aSaveIsNotSentWhileItIsBeingRestored() async throws {
        let game = try NxnativeStandIn()
        defer { game.remove() }
        let saves = HeldSaves(held: .restore)
        let runtime = NxnativeStandIn.runtime(at: game.root, saves: saves)
        let title = game.build.title, folder = game.root, done = Done()
        async let restored: Void = {
            _ = try await runtime.restoreSave(of: title, part: .player(.primary), from: folder)
            await done.add("restored")
        }()
        await saves.untilHeld()
        async let sent: Void = {
            _ = try await runtime.sendSave(of: title, part: .player(.primary), cloud: SaveCloudPlace(folder: folder, people: [:], device: nil), over: nil)
            await done.add("sent")
        }()
        try await eventually { runtime.saves.work.waiting(for: title) == 1 }
        let early = await done.names
        saves.release.signal()
        _ = try await (restored, sent)
        #expect(early.isEmpty)
        #expect(await done.names == ["restored", "sent"])
    }

    @Test func aStartingGamesSaveIsNotTouched() async throws {
        let game = try NxnativeStandIn()
        defer { game.remove() }
        let saves = HeldSaves(held: .report)
        let runtime = NxnativeStandIn.runtime(at: game.root, saves: saves)
        let build = game.build, folder = game.root, part = SavePart.player(.primary)
        let plan = try game.plan("frame exit:0", saves: SavePlan(starts: [part: SaveStart(choice: .cloud, against: nil)], cloud: SaveCloudPlace(folder: folder, people: [.primary: "ana"], device: nil)))
        async let started = runtime.start(plan)
        await saves.untilHeld()
        await #expect(throws: Reason.busy) { _ = try await runtime.restoreSave(of: build.title, part: part, from: folder) }
        await #expect(throws: Reason.busy) { _ = try await runtime.separateSaves(of: build) }
        await #expect(throws: Reason.busy) { try await runtime.eraseSave(of: build.title, part: part) }
        saves.release.signal()
        for await _ in try await started.events() {}
    }
}
