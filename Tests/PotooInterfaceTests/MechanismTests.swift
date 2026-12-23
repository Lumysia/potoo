import Foundation
import PotooInterface
import Testing

struct MechanismTests {
    struct Entry: Registrable, Equatable {
        var key: String
        var value: Int
    }

    @Test func registryRefusesDuplicatesAndKeepsOrder() throws {
        let registry = try Registry([Entry(key: "b", value: 1), Entry(key: "a", value: 2)])
        #expect(throws: Reason.self) { try registry.register(Entry(key: "a", value: 3)) }
        registry.upsert(Entry(key: "a", value: 4))
        registry.upsert(Entry(key: "c", value: 5))
        #expect(registry.all.map(\.key) == ["b", "a", "c"])
        #expect(registry["a"]?.value == 4)
        registry.remove("b")
        #expect(registry.all.map(\.key) == ["a", "c"])
    }

    @Test func aTitleFromOutsideNeverLeadsToAnotherFolder() throws {
        #expect(try Wire.decode([TitleID].self, from: Data(#"["0100AAAA00010000", "game-1"]"#.utf8)) == ["0100AAAA00010000", "game-1"])
        for title in ["", ".", "..", "../0100AAAA00010000", "a/b", "a\\\\b", ".hidden"] {
            #expect(throws: Reason.malformed) { try Wire.decode([TitleID].self, from: Data("[\"\(title)\"]".utf8)) }
            #expect(throws: Reason.malformed) { try Wire.decode([TitleID: Int].self, from: Data("{\"\(title)\": 1}".utf8)) }
        }
        #expect(try Wire.decode([SettingID].self, from: Data(#"["mod.x/y"]"#.utf8)) == ["mod.x/y"])
    }

    @Test func aTitleIsTheSameInEitherCase() throws {
        let title: TitleID = "0100AAAA00010000"
        #expect(TitleID("0100aaaa00010000") == title && "0100aaaa00010000" as TitleID == title)
        #expect(try Wire.decode([TitleID].self, from: Data(#"["0100aaaa00010000"]"#.utf8)) == [title])
        #expect(try Wire.decode([TitleID: Int].self, from: Data(#"{"0100aaaa00010000": 1}"#.utf8)) == [title: 1])
        #expect(String(describing: TitleID("0100aaaa00010000")) == "0100AAAA00010000")
        #expect(SettingID("mod.x") != SettingID("MOD.X"))
    }

    @Test func aStoredFileThatCantBeReadIsNeverReplaced() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("stored-file-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let stored = StoredFile<LocalHostSettings>(folder.appendingPathComponent("home/settings.json"))
        #expect(try stored.read() == nil)
        try stored.change(from: LocalHostSettings()) { $0.gameFolders = ["/Games"] }
        try stored.change(from: LocalHostSettings()) { $0.pipelineArchives = true }
        #expect(try stored.read() == LocalHostSettings(pipelineArchives: true, gameFolders: ["/Games"]))

        let damaged = Data(#"{"gameFolders":["/Games"]"#.utf8)
        try damaged.write(to: stored.url)
        #expect { try stored.change(from: LocalHostSettings()) { $0.pipelineArchives = false } } throws: { ($0 as? Reason)?.code == Reason.unreadableData.code }
        #expect(try Data(contentsOf: stored.url) == damaged)
    }

    @Test func settingsResolveByLayer() {
        let definition = SettingDefinition(id: "engine.x.fps", kind: .range(lower: 0, upper: 120, step: 1), title: "FPS", group: "Display", defaultValue: Varying(.int(30), exceptions: [.mac: .int(60)]), layers: [.person, .device, .session], delivery: .engine)
        #expect(definition.resolve([:], on: .iPhone) == ResolvedSetting(value: .int(30), layer: .registered))
        #expect(definition.resolve([:], on: .mac) == ResolvedSetting(value: .int(60), layer: .registered))
        #expect(definition.resolve([.person: .int(40), .device: .int(50)], on: .iPhone) == ResolvedSetting(value: .int(50), layer: .device))
        #expect(definition.resolve([.person: .int(40), .deviceClass: .int(45)], on: .iPhone) == ResolvedSetting(value: .int(40), layer: .person))
        #expect(definition.resolve([.person: .int(40), .session: .int(20)], on: .iPhone) == ResolvedSetting(value: .int(20), layer: .session))
    }

    @Test func valuesTheRegistrationNoLongerAcceptsAreIgnored() {
        let fps = SettingDefinition(id: "engine.x.fps", kind: .choice([SettingOption(value: .int(30), title: "30"), SettingOption(value: .int(60), title: "60")]), title: "FPS", group: "Display", defaultValue: Varying(.int(30)), delivery: .engine)
        #expect(fps.resolve([.person: .int(60)], on: .iPhone).value == .int(60))
        #expect(fps.resolve([.person: .int(120)], on: .iPhone) == ResolvedSetting(value: .int(30), layer: .registered))
        #expect(fps.resolve([.person: .int(60), .device: .string("fast")], on: .iPhone) == ResolvedSetting(value: .int(60), layer: .person))
        let scale = SettingDefinition(id: "engine.x.scale", kind: .range(lower: 0.5, upper: 2, step: 0.25), title: "Scale", group: "Display", defaultValue: Varying(.double(1)), delivery: .engine)
        #expect(scale.accepts(.double(1.5)))
        #expect(!scale.accepts(.double(3)))
        #expect(!scale.accepts(.bool(true)))
    }

    @Test func lateStreamsGetOnlyTheLatestProgress() async {
        let log = ReplayLog<Int>(supersedes: { new, old in new < 0 && old < 0 })
        log.append(1)
        log.append(-1)
        log.append(-2)
        log.append(2)
        log.finish()
        #expect(await Array(log.stream()) == [1, -2, 2])
    }

    @Test func cancellingAReaderWhileEventsArriveNeverDeadlocks() async {
        let rounds = Task.detached {
            for round in 0..<2000 {
                let hub = EventHub<Int>()
                let log = ReplayLog<Int>()
                let hubStream = hub.subscribe()
                let logStream = log.stream()
                let reader = Task {
                    for await _ in hubStream {}
                    for await _ in logStream {}
                }
                let sender = Task.detached {
                    for event in 0..<100 {
                        hub.send(event)
                        log.append(event)
                    }
                }
                for _ in 0..<round % 7 { await Task.yield() }
                reader.cancel()
                await sender.value
                log.finish()
                await reader.value
            }
        }
        #expect(await finishes(rounds, within: .seconds(30)))
    }

    @Test func hubReachesEverySubscriber() async {
        let hub = EventHub<Int>()
        let first = hub.subscribe()
        let second = hub.subscribe()
        hub.send(1)
        hub.send(2)
        hub.finish()
        #expect(await Array(first) == [1, 2])
        #expect(await Array(second) == [1, 2])
    }

    @Test func missingCapabilitiesGiveOneReason() {
        let have: Set<Capability> = [.cloudSaves, .onlineRooms]
        #expect(have.availability(of: [.onlineRooms]) == .available)
        #expect(have.availability(of: [.codeMods, .cheats, .onlineRooms]) == .unavailable(Reason.missingCapability.with(["capabilities": "cheats,code-mods"])))
    }

    @Test func artifactsGiveEachDeviceItsChunks() {
        let artifact = DataKindTests.artifact
        let ipad = DataKindTests.device
        var other = ipad
        other.gpuArchitecture = "apple10"
        #expect(artifact.chunks(for: ipad).map(\.digest) == ["file:1", "file:2"])
        #expect(artifact.chunks(for: other).map(\.digest) == ["file:1"])
    }
}

extension Array {
    init<S: AsyncSequence>(_ sequence: S) async where S.Element == Element, S.Failure == Never {
        var elements: [Element] = []
        for await element in sequence { elements.append(element) }
        self = elements
    }
}

func finishes(_ task: Task<Void, Never>, within limit: Duration) async -> Bool {
    let done = DispatchSemaphore(value: 0)
    Task.detached {
        await task.value
        done.signal()
    }
    return await withCheckedContinuation { (result: CheckedContinuation<Bool, Never>) in
        Thread {
            result.resume(returning: done.wait(timeout: .now() + .seconds(Int(limit.components.seconds))) == .success)
        }.start()
    }
}
