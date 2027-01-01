import EngineTools
import Foundation
@testable import NX2PotooCommands
import PotooBuildHost
import PotooInterface
import Synchronization
import Testing

struct EngineSetupsTests {
    private final class Bench: Sendable {
        let home = FileManager.default.temporaryDirectory.appending(path: "engine-setups-\(UUID().uuidString)", directoryHint: .isDirectory)
        let answer = Mutex<Result<EngineRelease, Reason>>(.failure(.offline))
        let asked = Mutex(0)
        let kept = Mutex<String?>(nil)
        let ready = Mutex<Set<String>>(["a", "b"])

        var folder: EngineFolder { EngineFolder(engine: LocalHostSettings.firstEngine, in: home) }

        func setups() throws -> EngineSetups {
            let keys = home.appending(path: "prod.keys")
            try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
            try Data().write(to: keys)
            let adapter = EngineAdapter(engine: LocalHostSettings.firstEngine) { [self] current throws(Reason) in
                asked.withLock { $0 += 1 }
                kept.withLock { $0 = current?.version.commit }
                return try answer.withLock { $0 }.get()
            } setUp: { _, output throws(Reason) in
                Self.engine(["by-hand"])
            } released: { [self] _, _, _, _ in Self.engine(ready.withLock { $0 }) }
            return EngineSetups(home: home, output: home, keys: keys, tools: HostTools(caches: home), adapters: [adapter])
        }

        private static func engine(_ ready: Set<String>) -> TestEngine {
            let engine = TestEngine(LocalHostSettings.firstEngine)
            engine.setReady(ready)
            return engine
        }

        func publish(_ commit: String, shaders: String? = nil) {
            answer.withLock { $0 = .success(EngineRelease(version: EngineVersion(name: commit, commit: commit), shaders: shaders)) }
        }
    }

    @Test func aNewHostWithoutANetworkSaysSoAndGetsTheNewestReleaseLater() async throws {
        let bench = Bench()
        defer { try? FileManager.default.removeItem(at: bench.home) }
        let setups = try bench.setups()
        #expect(try setups.read(nil).first?.missing == nil)
        await #expect(throws: Reason.offline) { try await setups.refresh(nil) }
        #expect(try setups.read(nil).first?.missing == .offline)
        bench.publish("a")
        try await setups.refresh(nil)
        let setup = try #require(try setups.read(nil).first)
        #expect(setup.missing == nil && setup.versions.map(\.commit) == ["a"])
    }

    @Test func aHostGoesOnWithWhatItHasAndAsksWhenAPersonDoes() async throws {
        let bench = Bench()
        defer { try? FileManager.default.removeItem(at: bench.home) }
        bench.publish("a")
        try await bench.setups().refresh(nil)
        bench.answer.withLock { $0 = .failure(.offline) }
        let restarted = try bench.setups()
        restarted.checkNow()
        await #expect(throws: Reason.offline) { try await restarted.refresh(nil) }
        #expect(try restarted.check(nil).problem == .offline)
        #expect(try restarted.read(nil).first?.missing == nil)
        #expect(try restarted.read(nil).first?.versions.map(\.commit) == ["a"])

        bench.publish("b")
        restarted.checkNow()
        try await restarted.refresh(nil)
        #expect(try restarted.check(nil).problem == nil)
        #expect(try restarted.read(nil).first?.versions.map(\.commit) == ["a", "b"])
        bench.publish("c")
        try await restarted.refresh(nil)
        #expect(bench.asked.withLock { $0 } == 3)
        try await restarted.refresh(LocalHostSettings(engines: [LocalHostSettings.firstEngine: .version(commit: "a")]), asked: true)
        #expect(try restarted.read(nil).first?.versions.map(\.commit) == ["a", "b", "c"])
        bench.publish("d")
        try await restarted.refresh(nil, asked: true)
        #expect(try restarted.read(nil).first?.versions.map(\.commit) == ["b", "d"])
    }

    @Test(arguments: UpdateFrequency.allCases) func aHostAsksAsOftenAsItsOwnerChoseAlsoAfterARestart(frequency: UpdateFrequency) async throws {
        let bench = Bench()
        defer { try? FileManager.default.removeItem(at: bench.home) }
        bench.publish("a")
        let settings = LocalHostSettings(engineUpdates: frequency)
        #expect(try bench.setups().check(settings).last == nil)
        try await bench.setups().refresh(settings)
        try await bench.setups().refresh(settings)
        #expect(bench.asked.withLock { $0 } == 1)
        for (days, asks) in [(2.0, [UpdateFrequency.daily]), (8, [.daily, .weekly])] {
            let before = bench.asked.withLock { $0 }, last = Date(timeIntervalSinceNow: -days * 24 * 3600)
            try bench.folder.lastCheck.write(last)
            #expect(try bench.setups().nextCheck(settings) == frequency.interval.map(last.addingTimeInterval))
            try await bench.setups().refresh(settings)
            #expect(bench.asked.withLock { $0 } == before + (asks.contains(frequency) ? 1 : 0))
        }
    }

    @Test func aHostThatNeverHadAnEngineTakesTheNewest() async throws {
        let bench = Bench()
        defer { try? FileManager.default.removeItem(at: bench.home) }
        bench.ready.withLock { $0 = [] }
        bench.publish("first", shaders: "one")
        try await bench.setups().refresh(nil, asked: true)
        bench.publish("second", shaders: "two")
        let setups = try bench.setups()
        try await setups.refresh(nil, asked: true, fetching: ["first"])
        #expect(bench.kept.withLock { $0 } == nil)
        #expect(try setups.read(nil).first?.versions.map(\.commit) == ["first", "second"], "the one being fetched keeps its tools")
        try await setups.refresh(nil, asked: true)
        #expect(try setups.read(nil).first?.versions.map(\.commit) == ["second"])
    }

    @Test func aHostTakesNewShadersAtMostOnceAWeek() async throws {
        let bench = Bench()
        bench.ready.withLock { $0 = ["a", "b", "c", "d"] }
        defer { try? FileManager.default.removeItem(at: bench.home) }
        let asksKeeping = { () async throws -> String? in
            try await bench.setups().refresh(nil, asked: true)
            return bench.kept.withLock { $0 }
        }
        bench.publish("a")
        #expect(try await asksKeeping() == nil)
        bench.publish("b", shaders: "one")
        #expect(try await asksKeeping() == nil)
        let taken = try #require(try bench.folder.newShaders.read())
        bench.publish("c", shaders: "one")
        #expect(try await asksKeeping() == "b")
        #expect(try bench.folder.newShaders.read() == taken)
        try bench.folder.newShaders.write(Date(timeIntervalSinceNow: -6 * 24 * 3600))
        #expect(try await asksKeeping() == "c")
        let lastWeek = Date(timeIntervalSinceNow: -8 * 24 * 3600)
        try bench.folder.newShaders.write(lastWeek)
        bench.publish("d", shaders: "two")
        #expect(try await asksKeeping() == nil)
        #expect(try #require(try bench.folder.newShaders.read()) > lastWeek)
        #expect(try await asksKeeping() == "d")
    }

    @Test func anEngineThatIsOffStillSaysWhichVersionItWouldGet() async throws {
        let bench = Bench()
        defer { try? FileManager.default.removeItem(at: bench.home) }
        let setups = try bench.setups(), off = LocalHostSettings(engines: [LocalHostSettings.firstEngine: .off])
        try await setups.refresh(off)
        #expect(try setups.check(off) == EngineCheck(), "nobody waits for an engine that is off")
        bench.publish("a")
        try await setups.refresh(off)
        #expect(try setups.read(off).first?.versions.map(\.commit) == ["a"])
    }

    @Test func anEngineKeptByHandAsksNobody() async throws {
        let bench = Bench()
        defer { try? FileManager.default.removeItem(at: bench.home) }
        let setups = try bench.setups()
        try bench.folder.versions.write([EngineVersion(name: "mine", commit: "by-hand")])
        try await setups.refresh(nil)
        #expect(bench.asked.withLock { $0 } == 0)
        #expect(try setups.read(nil).first?.versions.map(\.commit) == ["by-hand"])
    }

    @Test(arguments: [true, false]) func onlyAnEngineThatReadsWithConsoleKeysWaitsForThem(needsKeys: Bool) throws {
        let home = FileManager.default.temporaryDirectory.appending(path: "engine-setups-\(UUID().uuidString)", directoryHint: .isDirectory)
        let engine = TestEngine("lantern", needsConsoleKeys: needsKeys)
        let adapter = EngineAdapter(engine: "lantern") { _ throws(Reason) in throw .offline } setUp: { _, _ throws(Reason) in engine } released: { _, _, _, _ in engine }
        let setups = EngineSetups(home: home, output: home, keys: home.appending(path: "prod.keys"), tools: HostTools(caches: home), adapters: [adapter])
        #expect(try setups.read(nil).first?.missing == (needsKeys ? .consoleKeysNeeded : nil))
    }
}
