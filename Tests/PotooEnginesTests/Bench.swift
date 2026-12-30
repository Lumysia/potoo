import EngineStandIns
import Foundation
import PotooInterface
import PotooKeeping
import PotooNxnative
import Testing

enum Engine: String, CaseIterable, CustomTestStringConvertible {
    case nxnative
    case macNative
    case s2arm
    case ppsspp
    case tribespad

    /// Those whose games may keep a save that belongs to the device.
    static let withDeviceSaves = forSwitch
    /// Those whose mods and cheats are a Switch game's.
    static let forSwitch: [Engine] = [.nxnative, .macNative, .s2arm]

    var testDescription: String { rawValue }

    var standIn: any StandIn.Type {
        switch self {
        case .nxnative: NxnativeStandIn.self
        case .macNative: MacNativeStandIn.self
        case .s2arm: S2ArmStandIn.self
        case .ppsspp: PSPStandIn.self
        case .tribespad: TribesPadStandIn.self
        }
    }
}

/// One device: a game made by each engine, and the one store their saves are in.
struct Bench {
    /// What lives as long as the app does.
    struct App {
        let store: NxnativeRuntime
        let engines: [Engine: any EngineRuntime]

        subscript(_ engine: Engine) -> any EngineRuntime { engines[engine]! }
    }

    static let mac = DeviceInfo(id: "mac", deviceClass: .mac, os: OSVersion(27), gpuArchitecture: "applegpu_g15s")
    static let title: TitleID = "0100000000010000"

    let root = FileManager.default.temporaryDirectory.appendingPathComponent("potoo-engines-\(UUID().uuidString)", isDirectory: true)
    private let games: [Engine: any StandIn]

    init(keeping kinds: Set<SaveKind> = [.player]) throws {
        let root = root
        games = try Dictionary(uniqueKeysWithValues: Engine.allCases.map { ($0, try $0.standIn.init(root: root, kinds: kinds)) })
    }

    subscript(_ engine: Engine) -> any StandIn { games[engine]! }

    func app(pace: SessionPace = NxnativeStandIn.pace) -> App {
        let store = NxnativeStandIn.runtime(in: root, keeper: KeeperProgram.standIn(in: root), pace: pace)
        return App(store: store, engines: games.mapValues { $0.runtime(beside: store, pace: pace) })
    }

    /// Whether the engine's keeper has written that a send failed.
    func hasFailedToSend(_ engine: Engine) -> Bool {
        let log = NxnativeStandIn.places(in: root).caches.appendingPathComponent("logs/session-\(engine.rawValue.lowercased())/potoo.log")
        return (try? String(contentsOf: log, encoding: .utf8))?.contains(" send ! save ") ?? false
    }

    func play(_ steps: String, on engine: Engine, in app: App, during event: (EngineEvent, any EngineSession) async throws -> Void = { _, _ in }) async throws -> [EngineEvent] {
        try await self[engine].play(self[engine].plan(steps), on: app[engine], during: event)
    }

    func put(_ text: String, as part: SavePart = .player(.primary), in app: App) async throws {
        let copy = root.appendingPathComponent("put-\(UUID().uuidString)", isDirectory: true), save = SaveCopy.save(in: copy)
        try FileManager.default.createDirectory(at: save, withIntermediateDirectories: true)
        try Data(text.utf8).write(to: save.appendingPathComponent(ShelfOfSaves.file))
        _ = try await app.store.restoreSave(of: Self.title, part: part, from: copy)
    }

    func save(_ part: SavePart = .player(.primary), in app: App) async throws -> String? {
        let copy = root.appendingPathComponent("take-\(UUID().uuidString)", isDirectory: true)
        try await app.store.exportLocalSave(of: Self.title, part: part, to: copy)
        return ShelfOfSaves.text(in: SaveCopy.save(in: copy))
    }

    func game(of session: SessionID, on engine: Engine) -> Int32? {
        let place = engine == .nxnative ? "engine" : "engine/\(engine.rawValue.lowercased())"
        return SessionFolder(url: root.appendingPathComponent("\(place)/sessions/\(session.rawValue)", isDirectory: true)).readProcessID()
    }

    /// The keeper of a session, which is what started its game.
    func keeper(of session: SessionID, on engine: Engine) throws -> Int32? {
        guard let game = game(of: session, on: engine) else { return nil }
        let process = Process(), output = Pipe()
        process.executableURL = URL(filePath: "/bin/ps")
        process.arguments = ["-o", "ppid=", "-p", String(game)]
        process.standardOutput = output
        try process.run()
        process.waitUntilExit()
        return Int32(String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines))
    }

    func remove() { try? FileManager.default.removeItem(at: root) }
}
