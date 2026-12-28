import EngineStandIns
import Foundation
import PotooInterface
import PotooNxnative

/// One cloud, and Ana's place in it, for any number of benches.
struct Cloud {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("potoo-cloud-\(UUID().uuidString)", isDirectory: true)
    let place: SaveCloudPlace

    init() throws {
        let players = root.appendingPathComponent("players", isDirectory: true), device = root.appendingPathComponent("ana", isDirectory: true)
        for folder in [players, device] { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
        place = SaveCloudPlace(folder: players, people: [.primary: "ana"], device: SaveCloudPlace.Device(owner: "ana", folder: device))
    }

    func digest(_ part: SavePart = .player(.primary), in app: Bench.App) async throws -> Digest? {
        try await app.store.saveReport(of: Bench.title, part: part, cloud: place).cloud?.digest
    }

    /// Read as another device reads it.
    func save(_ part: SavePart = .player(.primary)) async throws -> String? {
        let bench = try Bench(), app = bench.app()
        defer { bench.remove() }
        guard let digest = try await digest(part, in: app) else { return nil }
        let copy = bench.root.appendingPathComponent("cloud", isDirectory: true)
        do {
            try await app.store.exportCloudSave(of: Bench.title, part: part, cloud: place, expecting: digest, to: copy)
        } catch Reason.cloudChanged {
            return nil
        }
        return ShelfOfSaves.text(in: SaveCopy.save(in: copy))
    }

    /// Put there by another device that had seen what is there.
    func put(_ text: String, as part: SavePart = .player(.primary)) async throws {
        let bench = try Bench(), app = bench.app()
        defer { bench.remove() }
        try await bench.put(text, as: part, in: app)
        try await app.store.allowSend(of: Bench.title, part: part, over: digest(part, in: app), in: place)
        guard try await app.store.sendSave(of: Bench.title, part: part, cloud: place) else { throw Reason.cloudUnavailable }
    }

    private var aside: URL { root.appendingPathComponent("aside", isDirectory: true) }

    /// A file where the folder was keeps everyone out, root too, whom permissions don't stop.
    func goAway() throws {
        try FileManager.default.moveItem(at: place.folder, to: aside)
        try Data().write(to: place.folder)
    }

    func comeBack() throws {
        try FileManager.default.removeItem(at: place.folder)
        try FileManager.default.moveItem(at: aside, to: place.folder)
    }

    func plan(_ steps: String, on engine: Engine, of bench: Bench, taking choice: SaveChoice? = nil, in app: Bench.App? = nil) async throws -> SessionPlan {
        var starts: [SavePart: SaveStart] = [:]
        if let choice, let app { starts[.player(.primary)] = SaveStart(choice: choice, against: try await digest(in: app)) }
        return try bench[engine].plan(steps, saves: SavePlan(starts: starts, cloud: place))
    }

    func remove() {
        try? FileManager.default.removeItem(at: root)
    }
}
