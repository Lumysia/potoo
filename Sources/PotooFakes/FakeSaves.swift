import Foundation
import PotooInterface

/// Saves on one device: names both copies through the engine's report, decides from the save
/// lineage whether they lie on one line of play, records commits and choices in the lineage
/// (kept on the device for local-only slots), and keeps every commit and every replaced copy
/// as a snapshot whose cleanliness is worked out when it is read.
public actor FakeSaves: Saves {
    private let engine: FakeEngineRuntime
    private let cloud: any SaveCloud
    private let storage: any AppStorage
    private let device: DeviceID
    private var kept: [String: [Kept]] = [:]
    private var localHistory: [String: [SaveLineageEntry]] = [:]
    private var latest: [String: String] = [:]
    private var policies: [TitleID: UserIDPolicy] = [:]
    private let hub = EventHub<SaveChange>()

    public init(engine: FakeEngineRuntime, cloud: any SaveCloud, storage: any AppStorage, device: DeviceID) {
        self.engine = engine
        self.cloud = cloud
        self.storage = storage
        self.device = device
    }

    public func check(_ title: TitleID, slot: UserSlot, expected: Digest?) async throws(Reason) -> SaveCheck {
        guard slot.syncsToCloud else { return .ready(SaveDecision(choice: .offline)) }
        guard case .available = await cloud.status() else {
            return .ask(.cloudUnavailable(.cloudUnavailable))
        }
        try await cloud.download(title)
        let report = try await engine.saveReport(of: title, slot: slot, cloudFolder: try await cloud.folder(of: title))
        let lineage = try await cloud.lineage(of: title, slot: slot)
        let local = report.local
        let remote = report.cloud
        if let expected, remote?.digest != expected, local?.digest != expected {
            return .ask(.cloudBehind(expected: expected, cloud: remote))
        }
        let heads = lineage.heads
        if lineage.forked { return .ask(.fork(heads: heads, local: local, cloud: remote)) }
        guard let remote else { return .ready(SaveDecision(choice: .local)) }
        if local?.digest == remote.digest { return .ready(SaveDecision(choice: .local, against: remote.digest)) }
        guard lineage.knows(remote.digest) else { return .ask(.cloudUnknown(heads: heads, local: local, cloud: remote)) }
        guard let local else { return .ready(SaveDecision(choice: .cloud, against: remote.digest)) }
        guard let head = heads.first, lineage.isOnPath(local.digest, to: head), lineage.isOnPath(remote.digest, to: head) else {
            return .ask(.fork(heads: heads, local: local, cloud: remote))
        }
        if remote.digest == head.digest { return .ready(SaveDecision(choice: .cloud, against: remote.digest)) }
        if local.digest == head.digest { return .ready(SaveDecision(choice: .local, against: remote.digest)) }
        return .ask(.cloudBehind(expected: head.digest, cloud: remote))
    }

    public func plan(_ title: TitleID, slot: UserSlot, decision: SaveDecision) async throws(Reason) -> SavePlan {
        let key = Self.key(title, slot)
        let syncing = slot.syncsToCloud && decision.choice != .offline
        let folder = syncing ? try await cloud.folder(of: title) : nil
        let report = try await engine.saveReport(of: title, slot: slot, cloudFolder: folder ?? URL(fileURLWithPath: "/"))
        if syncing, report.cloud?.digest != decision.against { throw .cloudChanged }
        let lineage = await lineage(title, slot)
        let chosen = decision.choice == .cloud ? report.cloud?.digest : report.local?.digest
        let start = chosen.flatMap { lineage.version(of: $0) }
        latest[key] = start?.id
        if let folder {
            if decision.choice == .local, let replaced = report.cloud, replaced.digest != report.local?.digest {
                let location = storage.folder(.snapshots).appendingPathComponent("\(title)/\(slot.rawValue)/cloud-\(replaced.digest.rawValue)")
                try await engine.exportCloudSave(of: title, slot: slot, cloudFolder: folder, to: location)
                kept[key, default: []].append(Kept(snapshot: SaveSnapshot(title: title, slot: slot, commit: 0, gameBuild: lineage.version(of: replaced.digest)?.gameBuild ?? "unknown", digest: replaced.digest, taken: replaced.modified, clean: false, location: location), entry: lineage.version(of: replaced.digest)?.id))
            }
            if decision.choice == .cloud, let replaced = report.local, replaced.digest != report.cloud?.digest {
                let location = storage.folder(.snapshots).appendingPathComponent("\(title)/\(slot.rawValue)/local-\(replaced.digest.rawValue)")
                try await engine.exportLocalSave(of: title, slot: slot, to: location)
                kept[key, default: []].append(Kept(snapshot: SaveSnapshot(title: title, slot: slot, commit: 0, gameBuild: lineage.version(of: replaced.digest)?.gameBuild ?? "unknown", digest: replaced.digest, taken: replaced.modified, clean: false, location: location), entry: lineage.version(of: replaced.digest)?.id))
            }
        }
        if let chosen, !decision.settles.isEmpty {
            let picked = lineage.entries.first { decision.settles.contains($0.id) && $0.digest == chosen } ?? start
            let choiceEntry = SaveLineageEntry(title: title, slot: slot, digest: chosen, parents: decision.settles, device: device, gameBuild: nil, at: Date(), origin: .chosen, clean: true, chosen: picked?.id)
            try await append(choiceEntry)
            latest[key] = choiceEntry.id
        } else if let start, let head = lineage.heads.first, lineage.heads.count == 1, head.id != start.id, head.device == device, lineage.isOnPath(start.digest, to: head) {
            let fellBack = SaveLineageEntry(title: title, slot: slot, digest: start.digest, parents: [head.id], device: device, gameBuild: start.gameBuild, at: Date(), origin: .restored, clean: start.clean)
            try await append(fellBack)
            latest[key] = fellBack.id
        }
        guard let folder else { return .localOnly }
        return SavePlan(choice: decision.choice, against: decision.against, cloudFolder: folder)
    }

    public func committed(_ title: TitleID, _ commit: SaveCommit, gameBuild: GameBuildID, clean: Bool) async {
        let key = Self.key(title, commit.slot)
        guard !(kept[key] ?? []).contains(where: { $0.snapshot.commit == commit.number && $0.snapshot.digest == commit.digest }) else { return }
        let entry = SaveLineageEntry(title: title, slot: commit.slot, digest: commit.digest, parents: latest[key].map { [$0] } ?? [], device: device, gameBuild: gameBuild, at: commit.at, origin: .played, clean: clean)
        try? await append(entry)
        latest[key] = entry.id
        let folder = storage.folder(.snapshots).appendingPathComponent("\(title)/\(commit.slot.rawValue)/\(commit.number)")
        do {
            try await engine.snapshotSave(of: title, slot: commit.slot, commit: commit.number, to: folder)
        } catch {
            return
        }
        kept[key, default: []].append(Kept(snapshot: SaveSnapshot(title: title, slot: commit.slot, commit: commit.number, gameBuild: gameBuild, digest: commit.digest, taken: commit.at, clean: false, location: folder), entry: entry.id))
        hub.send(.committed(title, commit))
    }

    public func snapshots(of title: TitleID, slot: UserSlot) async -> [SaveSnapshot] {
        let lineage = await lineage(title, slot)
        let byID = Dictionary(lineage.entries.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return (kept[Self.key(title, slot)] ?? []).map { kept in
            var snapshot = kept.snapshot
            snapshot.clean = kept.entry.flatMap { byID[$0] }.map(lineage.isClean) ?? false
            return snapshot
        }.sorted { $0.commit < $1.commit }
    }

    public func restore(_ snapshot: SaveSnapshot) async throws(Reason) {
        let restored = try await engine.restoreSave(of: snapshot.title, slot: snapshot.slot, from: snapshot.location)
        let key = Self.key(snapshot.title, snapshot.slot)
        let entry = SaveLineageEntry(title: snapshot.title, slot: snapshot.slot, digest: restored.digest, parents: latest[key].map { [$0] } ?? [], device: device, gameBuild: snapshot.gameBuild, at: Date(), origin: .restored, clean: snapshot.clean)
        try await append(entry)
        latest[key] = entry.id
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

    private struct Kept {
        var snapshot: SaveSnapshot
        var entry: String?
    }

    private func lineage(_ title: TitleID, _ slot: UserSlot) async -> SaveLineage {
        guard slot.syncsToCloud else { return SaveLineage(localHistory[Self.key(title, slot)] ?? []) }
        return (try? await cloud.lineage(of: title, slot: slot)) ?? SaveLineage([])
    }

    private func append(_ entry: SaveLineageEntry) async throws(Reason) {
        guard entry.slot.syncsToCloud else {
            localHistory[Self.key(entry.title, entry.slot), default: []].append(entry)
            return
        }
        try await cloud.append(entry)
    }

    private static func key(_ title: TitleID, _ slot: UserSlot) -> String {
        "\(title)/\(slot.rawValue)"
    }
}
