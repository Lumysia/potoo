import Foundation
import PotooInterface

/// Saves on one device: compares the engine's local save with the cloud against the last
/// version both agreed on, plans what the engine may do, and snapshots every commit to files
/// achievements can read.
public actor FakeSaves: Saves {
    private let engine: FakeEngineRuntime
    private let cloud: any SaveCloud
    private let storage: any AppStorage
    private var agreed: [String: Digest] = [:]
    private var kept: [String: [SaveSnapshot]] = [:]
    private var policies: [TitleID: UserIDPolicy] = [:]
    private let hub = EventHub<SaveChange>()

    public init(engine: FakeEngineRuntime, cloud: any SaveCloud, storage: any AppStorage) {
        self.engine = engine
        self.cloud = cloud
        self.storage = storage
    }

    public func check(_ title: TitleID, slot: UserSlot, expected: Digest?) async throws(Reason) -> SaveCheck {
        guard slot.syncsToCloud else { return .ready(.offline) }
        guard case .available = await cloud.status() else {
            return .ask(.cloudUnavailable(Reason("cloud-unavailable")))
        }
        let local = try await engine.localSave(of: title, slot: slot)
        let remote = try await cloud.latest(of: title, slot: slot)
        if let expected, remote?.digest != expected, local?.digest != expected {
            return .ask(.cloudBehind(expected: expected, cloud: remote))
        }
        guard let remote else { return .ready(.local) }
        guard let local else { return .ready(.cloud) }
        if local.digest == remote.digest { return .ready(.local) }
        let base = agreed[Self.key(title, slot)]
        switch (local.digest != base, remote.digest != base) {
        case (true, true): return .ask(.conflict(local: local, cloud: remote))
        case (false, true): return .ready(.cloud)
        default: return .ready(.local)
        }
    }

    public func plan(_ title: TitleID, slot: UserSlot, choice: SaveChoice, firstLaunch: Bool) async throws(Reason) -> SavePlan {
        guard slot.syncsToCloud, choice != .offline else { return .localOnly }
        if choice == .cloud, let remote = try await cloud.latest(of: title, slot: slot) {
            agreed[Self.key(title, slot)] = remote.digest
        }
        return SavePlan(choice: choice, cloudFolder: try await cloud.folder(of: title), uploadsAllowed: !firstLaunch)
    }

    public func committed(_ title: TitleID, _ commit: SaveCommit, gameBuild: GameBuildID) async {
        let key = Self.key(title, commit.slot)
        guard !(kept[key] ?? []).contains(where: { $0.commit == commit.number && $0.digest == commit.digest }) else { return }
        let location = storage.folder(.temporary).appendingPathComponent("snapshots/\(title)/\(commit.slot.rawValue)/\(commit.number)")
        let data = await engine.localSaveData(of: title, slot: commit.slot) ?? Data()
        try? FileManager.default.createDirectory(at: location.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: location)
        if case .available = await cloud.status(), (try? await cloud.latest(of: title, slot: commit.slot))??.digest == commit.digest {
            agreed[key] = commit.digest
        }
        kept[key, default: []].append(SaveSnapshot(title: title, slot: commit.slot, commit: commit.number, gameBuild: gameBuild, digest: commit.digest, taken: commit.at, location: location))
        hub.send(.committed(title, commit))
    }

    public func snapshots(of title: TitleID, slot: UserSlot) async -> [SaveSnapshot] {
        kept[Self.key(title, slot)] ?? []
    }

    public func restore(_ snapshot: SaveSnapshot) async throws(Reason) {
        guard let data = FileManager.default.contents(atPath: snapshot.location.path) else { throw .notFound }
        await engine.setLocalSave(data, of: snapshot.title, slot: snapshot.slot)
        hub.send(.changed(snapshot.title))
    }

    public func policy(of title: TitleID) async -> UserIDPolicy {
        policies[title] ?? .perDevice
    }

    public func setPolicy(_ policy: UserIDPolicy, of title: TitleID) async throws(Reason) {
        policies[title] = policy
        hub.send(.changed(title))
    }

    public nonisolated func changes() -> AsyncStream<SaveChange> {
        hub.subscribe()
    }

    private static func key(_ title: TitleID, _ slot: UserSlot) -> String {
        "\(title)/\(slot.rawValue)"
    }
}
