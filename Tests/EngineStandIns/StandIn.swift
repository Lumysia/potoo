import Foundation
import PotooInterface
import PotooKeeping
import PotooNxnative

/// A script in the place of an engine's game. It takes the engine's own launch and tells its story the way that engine does.
/// Every one knows these steps: `frame`, `save:<text>` (the game's save), `device:<text>` (the device's, beside a player's),
/// `go:<name>` (waits for that go), `wait` (for a stop), `kill`, `crash` and `exit:<status>`. It leaves `env`, and `loaded`,
/// the saves it found. One whose engine takes them also knows `mod` (leaves the `shared.txt` the game finds), `cheats`
/// (leaves those that are on) and `cheat:<name>` (waits until that one is on, and leaves it in `turned`).
package protocol StandIn: Sendable {
    init(root: URL, kinds: Set<SaveKind>) throws

    var root: URL { get }
    var build: InstalledBuild { get }
    var program: URL { get }

    func runtime(beside nxnative: NxnativeRuntime, pace: SessionPace) -> any EngineRuntime
}

package enum StandInMark: String, CaseIterable {
    case device
    case refuse
}

extension StandIn {
    package static var title: TitleID { "0100000000010000" }
    static var testIsThere: String { "[ -d \"$here\" ] && kill -0 \(ProcessInfo.processInfo.processIdentifier) 2>/dev/null" }
    package static var pace: SessionPace { SessionPace(look: .milliseconds(20), quiet: 0.1, beat: 0.05, assumedShown: 60) }

    package init(kinds: Set<SaveKind> = [.player]) throws {
        try self.init(root: FileManager.default.temporaryDirectory.appendingPathComponent("potoo-engine-\(UUID().uuidString)", isDirectory: true), kinds: kinds)
    }

    package var tools: URL { program.deletingLastPathComponent() }

    package func stage(_ steps: String) throws {
        let kept = Set(StandInMark.allCases.map(\.rawValue) + [program.lastPathComponent])
        for name in try FileManager.default.contentsOfDirectory(atPath: tools.path) where !kept.contains(name) {
            try FileManager.default.removeItem(at: tools.appendingPathComponent(name))
        }
        try Data(steps.utf8).write(to: tools.appendingPathComponent("steps"))
        let texts = Set(steps.split(separator: " ").filter { $0.hasPrefix("save:") || $0.hasPrefix("device:") }.map { String($0.drop { $0 != ":" }.dropFirst()) })
        let digests = try texts.map { "\($0) \(try NxnativeStandIn.digest(of: $0).rawValue)\n" }
        try Data(digests.joined().utf8).write(to: tools.appendingPathComponent("digests"))
    }

    package func plan(_ steps: String, slot: UserSlot = .primary, users: [UserSlot: SessionUser]? = nil, saves: SavePlan = .localOnly) throws -> SessionPlan {
        try stage(steps)
        return SessionPlan(build: build, userSlot: slot, users: users ?? [slot: SessionUser(name: "Ana")], saves: saves, offline: true)
    }

    package func play(_ plan: SessionPlan, on runtime: any EngineRuntime, during event: (EngineEvent, any EngineSession) async throws -> Void = { _, _ in }) async throws -> [EngineEvent] {
        let session = try await runtime.start(plan)
        var events: [EngineEvent] = []
        for await told in session.events() {
            events.append(told)
            try await event(told, session)
        }
        return withExtendedLifetime(runtime) { events }
    }

    package func go(_ name: String = "next") {
        _ = FileManager.default.createFile(atPath: tools.appendingPathComponent(name).path, contents: nil)
    }

    package func mark(_ mark: StandInMark) { go(mark.rawValue) }

    package func read(_ name: String) -> String? {
        try? String(contentsOf: tools.appendingPathComponent(name), encoding: .utf8)
    }

    package func remove() { root.removeAtOnce() }

    static func control(_ kinds: Set<SaveKind>) -> Data {
        var control = Data(count: 0x4000)
        control.replaceSubrange(0..<7, with: Data("Lantern".utf8))
        for (kind, offset) in [(SaveKind.player, 0x3080), (.device, 0x3090)] where kinds.contains(kind) { control[offset + 1] = 1 }
        return control
    }

    static func install(_ data: Data, at file: URL, runs: Bool = false) throws {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: file)
        if runs { try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path) }
    }
}

extension URL {
    /// Takes the whole folder away in one step, so a game or keeper still writing in it can't keep a part of it.
    package func removeAtOnce() {
        let gone = appendingPathExtension("gone")
        try? FileManager.default.moveItem(at: self, to: gone)
        try? FileManager.default.removeItem(at: gone)
    }
}
