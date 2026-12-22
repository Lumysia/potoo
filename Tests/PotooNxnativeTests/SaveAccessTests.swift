import Dispatch
import Foundation
import PotooInterface
import Testing
@testable import PotooNxnative

struct HeldSaves: SaveCalls {
    let entered = DispatchSemaphore(value: 0)
    let release = DispatchSemaphore(value: 0)
    var holdsReport = false

    private func hold() {
        entered.signal()
        release.wait()
    }

    func report(of title: TitleID, slot: UserSlot, cloudFolder: URL) throws(Reason) -> SaveReport {
        if holdsReport { hold() }
        return SaveReport(local: nil, cloud: nil)
    }
    func exportCloud(of title: TitleID, slot: UserSlot, cloudFolder: URL, to target: URL) throws(Reason) {}
    func send(of title: TitleID, slot: UserSlot, cloudFolder: URL) throws(Reason) -> Bool { true }
    func restore(of title: TitleID, slot: UserSlot, from source: URL) throws(Reason) -> SaveVersion {
        if !holdsReport { hold() }
        return SaveVersion(digest: "restored", modified: Date())
    }
    func exportLocal(of title: TitleID, slot: UserSlot, to target: URL) throws(Reason) {}
    func hash(of save: URL) throws(Reason) -> String? { nil }

    func untilHeld() async {
        await withCheckedContinuation { continuation in
            DispatchQueue.global().async {
                entered.wait()
                continuation.resume()
            }
        }
    }
}

@Suite(.serialized, .timeLimit(.minutes(1))) struct SaveAccessTests {
    @Test func aGameStartsOnlyAfterItsSaveIsRestored() async throws {
        let game = try FakeGame()
        defer { game.remove() }
        let saves = HeldSaves()
        let runtime = FakeGame.runtime(at: game.root, saves: saves)
        let title = game.build.title
        async let restored = runtime.restoreSave(of: title, slot: .primary, from: game.root)
        await saves.untilHeld()
        let plan = game.plan("start wait-term")
        async let started = runtime.start(plan)
        try await Task.sleep(for: .milliseconds(300))
        let startedEarly = await runtime.running[plan.id] != nil
        saves.release.signal()
        #expect(!startedEarly)
        #expect(try await restored.digest == "restored")
        let session = try await started
        #expect(await runtime.running[plan.id] != nil)
        try await session.send(.stop)
        for await _ in session.events() {}
    }

    @Test func aStartingGamesSaveIsNotReplaced() async throws {
        let game = try FakeGame()
        defer { game.remove() }
        let saves = HeldSaves(holdsReport: true)
        let runtime = FakeGame.runtime(at: game.root, saves: saves)
        let title = game.build.title
        async let started = runtime.start(game.plan("start frame end:quit exit:0", saves: SavePlan(choice: .cloud, against: nil, cloudFolder: game.root)))
        await saves.untilHeld()
        await #expect(throws: Reason.busy) { _ = try await runtime.restoreSave(of: title, slot: .primary, from: game.root) }
        saves.release.signal()
        for await _ in try await started.events() {}
    }
}
