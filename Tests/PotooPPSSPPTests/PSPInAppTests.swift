@testable import EngineStandIns
import Foundation
@testable import PotooGameApps
import PotooInterface
import PotooKeeping
import PotooNxnative
import PotooPSP
import PotooTestSupport
import Synchronization
import Testing
@testable import PotooPPSSPP

@Suite(.serialized, .timeLimit(.minutes(1))) struct PSPInAppTests {
    private final class AppGame: RunningGame {
        let played: any RunningGame
        let leaving: @Sendable () async -> Void
        let menu = EventHub<Void>()
        let overlays = Mutex<[OverlayState]>([])

        init(_ played: any RunningGame, leaving: @escaping @Sendable () async -> Void) {
            self.played = played
            self.leaving = leaving
        }

        var pid: Int32 { played.pid }
        func isRunning() -> Bool { played.isRunning() }
        func stop(asking: Bool) async { await played.stop(asking: asking) }
        func overlay(_ state: OverlayState) async { overlays.withLock { $0.append(state) } }
        func bringForward() async -> Bool { true }
        func overlayRequests() -> AsyncStream<Void> { menu.subscribe() }
    }

    private final class AppGames: GameLauncher {
        let program: URL
        let game = Mutex<AppGame?>(nil)

        init(_ program: URL) {
            self.program = program
        }

        func start(_ launch: GameLaunch, alive: AliveLock, leaving: @escaping @Sendable () async -> Void, exited: @escaping @Sendable (ExitRecord) -> Void) async throws(Reason) -> any RunningGame {
            var launch = launch
            launch.program = program
            let started = AppGame(try await ChildGames().start(launch, alive: alive, leaving: {}, exited: exited), leaving: leaving)
            game.withLock { $0 = started }
            return started
        }

        func running(_ pid: Int32, alive: AliveLock) -> (any RunningGame)? { game.withLock { $0 } }
    }

    @Test func whatWasSavedIsKeptBeforeTheAppIsSuspended() async throws {
        let stand = try PSPStandIn(), games = AppGames(stand.program), mine = SavePart.player(.primary)
        defer { stand.remove() }
        let live = stand.home.memory(of: ShelfOfSaves.users[.primary]!).appendingPathComponent("PSP/SAVEDATA", isDirectory: true)
        _ = try await stand.play(stand.plan("frame save:day2 go:next exit:0"), on: stand.runtimeInApp(games)) { event, _ in
            guard case .playable = event else { return }
            try await eventually { ShelfOfSaves.text(in: live) == "day2" }
            await games.game.withLock { $0 }?.leaving()
            #expect(stand.saves.here[mine] == "day2")
            stand.go()
        }
    }

    @Test func theMenuAndTheGameReachEachOther() async throws {
        let stand = try PSPStandIn(), games = AppGames(stand.program), runtime = try stand.runtimeInApp(games)
        defer { stand.remove() }
        let session = try await runtime.start(stand.plan("frame go:next exit:0"))
        let game = try #require(games.game.withLock { $0 }), requests = session.overlayRequests()
        game.menu.send(())
        #expect(await requests.first { _ in true } != nil)
        try await session.send(.overlay(.shown(suspendsGame: true)))
        #expect(game.overlays.withLock { $0 } == [.shown(suspendsGame: true)])
        stand.go()
        for await _ in session.events() {}
        withExtendedLifetime(runtime) {}
    }

    @Test func theFrameworkGeneratesNoCodeAndRunsOnlyWhereThereAreNoChildApps() async throws {
        let stand = try PSPStandIn(), games = AppGames(stand.program), runtime = try stand.runtimeInApp(games)
        defer { stand.remove() }
        let devices = [DeviceClass.iPhone, .iPad, .mac].map { DeviceInfo(id: "device", deviceClass: $0, os: OSVersion(27), gpuArchitecture: "applegpu_g15s") }
        var blocked: [DeviceClass] = []
        for device in devices where await runtime.launchBlocker(of: stand.build, on: device) != nil { blocked.append(device.deviceClass) }
        #expect(blocked == [.mac])
        _ = try await stand.play(stand.plan("frame exit:0"), on: runtime)
        #expect(try !Wire.decode(PSPApp.Config.self, from: Data(#require(stand.read("config")).utf8)).jit)
    }

    @Test(arguments: [true, false], [true, false]) func theSharedEnginePlaysWhatTheDeviceMayNotLoad(mayLoad: Bool, isSignedHere: Bool) async throws {
        let stand = try PSPStandIn(), shared = Shared(framework: stand.root.appendingPathComponent("PPSSPP.framework"), isSignedHere: isSignedHere)
        defer { stand.remove() }
        let engine = PSPEngine(.framework, shared: shared, signer: Signer(mayLoad: mayLoad)), install = stand.build.folder
        try await engine.ready(for: install)
        #expect(shared.uses.withLock { $0 } == 1)
        #expect(engine.codeInApp(of: install) == (isSignedHere ? shared.framework : nil))
        let brought = install.appendingPathComponent(PSPGame.framework, isDirectory: true)
        try PSPStandIn.install(Data(), at: brought.appendingPathComponent("PPSSPP"))
        try await engine.ready(for: install)
        #expect(shared.uses.withLock { $0 } == (mayLoad ? 1 : 2))
        #expect(engine.codeInApp(of: install)?.path == (mayLoad ? brought.path : isSignedHere ? shared.framework.path : nil))
        let launch = try engine.game(in: install, title: stand.places.appendingPathComponent("titles/game", isDirectory: true)).launch([GamePlayer(id: "me", name: "Me", isPlaying: true)], in: nil, inheriting: [:])
        #expect(launch.program.path == (mayLoad ? brought : shared.framework).appendingPathComponent("PPSSPP").path)
        let config = try Wire.decode(PSPApp.Config.self, from: Data(contentsOf: URL(fileURLWithPath: launch.arguments[0])))
        #expect(config.assets == (mayLoad ? install : shared.framework).appendingPathComponent(PSPGame.assets).path)
    }

    private final class Shared: PSPSharedEngine {
        let framework: URL
        let version = "1.0"
        let isSignedHere: Bool
        let uses = Mutex(0)

        init(framework: URL, isSignedHere: Bool) {
            self.framework = framework
            self.isSignedHere = isSignedHere
        }

        func ready() async throws(Reason) -> URL {
            uses.withLock { $0 += 1 }
            return framework
        }
    }

    private struct Signer: BundleSigner {
        let mayLoad: Bool

        func prepare(bundle: URL) throws(Reason) {}
        func blocker(ofBundle bundle: URL) -> Reason? { mayLoad ? nil : .unsupported }
    }
}
