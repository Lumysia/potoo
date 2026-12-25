import Foundation
import PotooFakes
import PotooInterface
import Testing

struct EngineChoiceTests {
    private let engines = try! EngineRegistry([EngineDescriptor(id: "one", name: "One", runtime: FakeEngineRuntime(device: "device")), EngineDescriptor(id: "two", name: "Two", runtime: FakeEngineRuntime(device: "device"))])

    private func device(_ kind: DeviceClass = .iPhone, os: OSVersion = OSVersion(26), lacks: Set<DeviceFeature>? = nil) -> DeviceInfo {
        DeviceInfo(id: "device", deviceClass: kind, os: os, gpuArchitecture: "g17p", lacks: lacks)
    }

    private func traits(_ engine: EngineID, needs: [DeviceFeature] = [], on devices: [DeviceClass] = [.iPhone, .mac]) -> EngineTraits {
        EngineTraits(engine: engine, name: "Engine", targets: devices.map { EngineTarget(device: $0, minimumOS: OSVersion(26)) }, needs: needs, buildsOn: [.macOS])
    }

    private func offer(_ traits: EngineTraits) -> EngineOffer {
        EngineOffer(traits: traits, versions: [EngineVersion(name: "1.0", commit: "c1"), EngineVersion(name: "1.0+potoo.1", commit: "c2")], current: "c2")
    }

    private func catalog(_ offers: [EngineOffer]) -> HostCatalog {
        let everywhere = Dictionary(uniqueKeysWithValues: offers.map { ($0.id, $0.traits.targets.map(\.device)) })
        return HostCatalog(games: [HostGame(title: "game", name: "Game", base: "base", versions: [HostGame.Version(update: nil, number: 0, engines: everywhere)])], engines: offers, published: Date())
    }

    private func choice(_ pick: EnginePick? = nil) -> PlayChoice {
        PlayChoice(title: "game", host: "host", base: "base", engine: pick, chosen: Date())
    }

    @Test func aDeviceGetsAnEngineOnlyWhenItRunsItsGames() throws {
        let needy = traits("one", needs: [.bcTextures])
        #expect(try needy.target(for: device()) == BuildTarget(platform: .iOS, minimumOS: OSVersion(26)))
        #expect(try needy.target(for: device(lacks: [.jit])) == BuildTarget(platform: .iOS, minimumOS: OSVersion(26)))
        #expect(throws: Reason.engineNeedsNewerChip) { try needy.target(for: device(lacks: [.bcTextures])) }
        #expect(throws: Reason.engineNeedsNewerSystem.with(["version": OSVersion(26).description])) { try needy.target(for: device(os: OSVersion(18))) }
        #expect(throws: Reason.noEngineForDevice) { try needy.target(for: device(.iPad)) }
        #expect(throws: Reason.noEngineForDevice) { try traits("one", needs: [.jit]).target(for: device(lacks: [.jit])) }
    }

    @Test func aPickIsUsedWhileTheHostOffersIt() throws {
        let catalog = catalog([offer(traits("one")), offer(traits("two"))])
        #expect(try catalog.engine(for: choice(), on: device(), with: engines) == BuildEngine(engine: "one", commit: "c2"))
        #expect(try catalog.engine(for: choice(EnginePick(engine: "one", commit: "c1")), on: device(), with: engines) == BuildEngine(engine: "one", commit: "c1"))
        #expect(try catalog.engine(for: choice(EnginePick(engine: "two")), on: device(), with: engines) == BuildEngine(engine: "two", commit: "c2"))
        #expect(try catalog.engine(for: choice(EnginePick(engine: "two", commit: "gone")), on: device(), with: engines) == BuildEngine(engine: "two", commit: "c2"))
        #expect(try catalog.engine(for: choice(EnginePick(engine: "three", commit: "c1")), on: device(), with: engines) == BuildEngine(engine: "one", commit: "c2"))
    }

    @Test func anEngineThisDeviceCantUseIsPassedOver() throws {
        let catalog = catalog([offer(traits("unknown")), offer(traits("one", needs: [.bcTextures])), offer(traits("two", on: [.mac]))])
        #expect(try catalog.engine(for: choice(), on: device(), with: engines).engine == "one")
        #expect(throws: Reason.engineNeedsNewerChip) { try catalog.engine(for: choice(), on: device(lacks: [.bcTextures]), with: engines) }
        #expect(try catalog.engine(for: choice(), on: device(.mac, lacks: [.bcTextures]), with: engines).engine == "two")
        #expect(throws: Reason.noEngineForDevice) { try HostCatalog(games: catalog.games, engines: [], published: Date()).engine(for: choice(), on: device(), with: engines) }
    }

    @Test func aVersionTheHostNoLongerListsIsNamedByItsCommit() {
        let offers = [offer(traits("one"))]
        #expect(offers.name(of: BuildEngine(engine: "one", commit: "c1")) == "Engine 1.0")
        #expect(offers.name(of: BuildEngine(engine: "two", commit: "0123456789abcdef")) == "two 012345678")
    }

    @Test func aNewHostStartsWithOneEngineAndKeepsThoseSetUpByHand() throws {
        let home = FileManager.default.temporaryDirectory.appending(path: "home-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: home) }
        var settings = LocalHostSettings()
        #expect(settings.setting(for: LocalHostSettings.firstEngine, in: home) == .newest)
        #expect(settings.setting(for: "two", in: home) == .off)

        let folder = EngineFolder(engine: "two", in: home)
        try FileManager.default.createDirectory(at: folder.url, withIntermediateDirectories: true)
        try Data("{}".utf8).write(to: folder.setup)
        #expect(settings.setting(for: "two", in: home) == .newest)
        settings.engines = ["two": .off, "three": .version(commit: "c1")]
        #expect(settings.setting(for: "two", in: home) == .off)
        #expect(settings.setting(for: "three", in: home) == .version(commit: "c1"))
    }
}
