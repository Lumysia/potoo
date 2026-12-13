import Foundation
import PotooInterface

/// Saves on one device: names both copies through the engine's report, decides from the save
/// lineage whether they lie on one line of play, records commits and choices in the lineage,
/// and keeps every commit and every replaced cloud copy as a snapshot.
public actor FakeSaves: Saves {
    private let engine: FakeEngineRuntime
    private let cloud: any SaveCloud
    private let storage: any AppStorage
    private let device: DeviceID
    private var kept: [String: [SaveSnapshot]] = [:]
    private var latest: [String: Digest] = [:]
    private var policies: [TitleID: UserIDPolicy] = [:]
    private let hub = EventHub<SaveChange>()

    public init(engine: FakeEngineRuntime, cloud: any SaveCloud, storage: any AppStorage, device: DeviceID) {
        self.engine = engine
        self.cloud = cloud
        self.storage = storage
        self.device = device
    }

    public func check(_ title: TitleID, slot: UserSlot, expected: Digest?) async throws(Reason) -> SaveCheck {
        guard slot.syncsToCloud else { return .ready(.offline, against: nil) }
        guard case .available = await cloud.status() else {
            return .ask(.cloudUnavailable(.cloudUnavailable))
        }
        try await cloud.download(title)
        let report = try await engine.saveReport(of: title, slot: slot, cloudFolder: try await cloud.folder(of: title))
        let lineage = try await cloud.lineage(of: title, slot: slot)
        let local = report.local
        if let expected, report.cloud?.digest != expected, local?.digest != expected {
            return .ask(.cloudBehind(expected: expected, cloud: report.cloud))
        }
        guard let remote = report.cloud else { return .ready(.local, against: nil) }
        if local?.digest == remote.digest { return .ready(.local, against: remote.digest) }
        guard lineage.knows(remote.digest) else { return .ask(.cloudUnknown(local: local, cloud: remote)) }
        guard let local else { return .ready(.cloud, against: remote.digest) }
        let heads = lineage.heads
        guard heads.count == 1, let head = heads.first, lineage.isOnPath(local.digest, to: head), lineage.isOnPath(remote.digest, to: head) else {
            return .ask(.conflict(local: local, cloud: remote))
        }
        if remote.digest == head { return .ready(.cloud, against: remote.digest) }
        if local.digest == head { return .ready(.local, against: remote.digest) }
        return .ask(.cloudBehind(expected: head, cloud: remote))
    }

    public func plan(_ title: TitleID, slot: UserSlot, choice: SaveChoice, against remote: Digest?, firstLaunch: Bool) async throws(Reason) -> SavePlan {
        let key = Self.key(title, slot)
        let folder = try? await cloud.folder(of: title)
        let report = try await engine.saveReport(of: title, slot: slot, cloudFolder: folder ?? URL(fileURLWithPath: "/"))
        let chosen = choice == .cloud ? report.cloud?.digest : report.local?.digest
        if let chosen { latest[key] = chosen }
        guard slot.syncsToCloud, choice != .offline, let folder else { return .localOnly }
        if choice == .local, let replaced = report.cloud, replaced.digest != report.local?.digest {
            let location = storage.folder(.temporary).appendingPathComponent("snapshots/\(title)/\(slot.rawValue)/replaced-\(replaced.digest.rawValue)")
            try await engine.exportCloudSave(of: title, slot: slot, cloudFolder: folder, to: location)
            kept[key, default: []].append(SaveSnapshot(title: title, slot: slot, commit: 0, gameBuild: "unknown", digest: replaced.digest, taken: replaced.modified, clean: false, location: location.appendingPathComponent("save")))
        }
        let lineage = try await cloud.lineage(of: title, slot: slot)
        let alternatives = Set(lineage.heads + [report.local?.digest, report.cloud?.digest].compactMap { $0 })
        if let chosen, alternatives.count > 1 {
            try await cloud.append(SaveLineageEntry(title: title, slot: slot, digest: chosen, parents: alternatives.subtracting([chosen]).sorted(), device: device, gameBuild: nil, at: Date(), origin: .chosen, clean: true))
        }
        return SavePlan(choice: choice, against: remote, cloudFolder: folder, uploadsAllowed: !firstLaunch)
    }

    public func committed(_ title: TitleID, _ commit: SaveCommit, gameBuild: GameBuildID, clean: Bool) async {
        let key = Self.key(title, commit.slot)
        let history = kept[key] ?? []
        guard !history.contains(where: { $0.commit == commit.number && $0.digest == commit.digest }) else { return }
        try? await cloud.append(SaveLineageEntry(title: title, slot: commit.slot, digest: commit.digest, parents: latest[key].map { [$0] } ?? [], device: device, gameBuild: gameBuild, at: commit.at, origin: .played, clean: clean))
        latest[key] = commit.digest
        let location = storage.folder(.temporary).appendingPathComponent("snapshots/\(title)/\(commit.slot.rawValue)/\(commit.number)")
        let data = await engine.localSaveData(of: title, slot: commit.slot) ?? Data()
        try? FileManager.default.createDirectory(at: location.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: location)
        let lineage = (try? await cloud.lineage(of: title, slot: commit.slot)) ?? SaveLineage([])
        kept[key, default: []].append(SaveSnapshot(title: title, slot: commit.slot, commit: commit.number, gameBuild: gameBuild, digest: commit.digest, taken: commit.at, clean: clean && lineage.isClean(commit.digest), location: location))
        hub.send(.committed(title, commit))
    }

    public func snapshots(of title: TitleID, slot: UserSlot) async -> [SaveSnapshot] {
        (kept[Self.key(title, slot)] ?? []).sorted { $0.commit < $1.commit }
    }

    public func restore(_ snapshot: SaveSnapshot) async throws(Reason) {
        guard let data = FileManager.default.contents(atPath: snapshot.location.path) else { throw .notFound }
        await engine.setLocalSave(data, of: snapshot.title, slot: snapshot.slot)
        let key = Self.key(snapshot.title, snapshot.slot)
        try await cloud.append(SaveLineageEntry(title: snapshot.title, slot: snapshot.slot, digest: FakeDigest.of(data), parents: latest[key].map { [$0] }?.filter { $0 != FakeDigest.of(data) } ?? [], device: device, gameBuild: snapshot.gameBuild, at: Date(), origin: .restored, clean: snapshot.clean))
        latest[key] = FakeDigest.of(data)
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
