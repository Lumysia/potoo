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
    private var recorded: Set<String> = []
    private var known: [String: (title: TitleID, slot: UserSlot)] = [:]
    private var policies: [TitleID: SavePolicy] = [:]
    private let hub = EventHub<SaveChange>()

    public init(engine: FakeEngineRuntime, cloud: any SaveCloud, storage: any AppStorage, device: DeviceID) {
        self.engine = engine
        self.cloud = cloud
        self.storage = storage
        self.device = device
    }

    public func check(_ title: TitleID, slot: UserSlot, expected: Digest?) async throws(Reason) -> SaveCheck {
        try await compare(title, slot: slot, expected: expected).check
    }

    public func standing(of title: TitleID, slot: UserSlot, expected: Digest?) async throws(Reason) -> SaveStanding {
        let compared = try await compare(title, slot: slot, expected: expected)
        let report: SaveReport?
        if let known = compared.report {
            report = known
        } else {
            report = try? await engine.saveReport(of: title, slot: slot, cloudFolder: URL(fileURLWithPath: "/"))
        }
        return SaveStanding(cloud: compared.cloud, folder: compared.folder, local: report?.local, cloudCopy: compared.folder == nil ? nil : report?.cloud, check: compared.check)
    }

    private struct Comparison {
        var cloud: SaveCloudStatus?
        var folder: URL?
        var report: SaveReport?
        var check: SaveCheck
    }

    private func compare(_ title: TitleID, slot: UserSlot, expected: Digest?) async throws(Reason) -> Comparison {
        guard slot.syncsToCloud else { return Comparison(check: .ready(SaveDecision(choice: .offline))) }
        let status = await cloud.status()
        guard case .available = status else {
            return Comparison(cloud: status, check: .ask(.cloudUnavailable(.cloudUnavailable)))
        }
        try await cloud.download(title)
        let folder = try await cloud.folder(of: title)
        let report = try await engine.saveReport(of: title, slot: slot, cloudFolder: folder)
        let lineage = try await cloud.lineage(of: title, slot: slot)
        return Comparison(cloud: status, folder: folder, report: report, check: Self.decide(report, lineage, expected))
    }

    private static func decide(_ report: SaveReport, _ lineage: SaveLineage, _ expected: Digest?) -> SaveCheck {
        let local = report.local
        let remote = report.cloud
        if let expected, ![local, remote].contains(where: { $0.map { lineage.descends($0.digest, from: expected) } ?? false }) {
            return .ask(.cloudBehind(newest: lineage.version(of: expected), cloud: remote))
        }
        let heads = lineage.heads
        if lineage.forked { return .ask(.fork(heads: heads, local: local, cloud: remote)) }
        let tip = heads.first
        guard let remote else {
            if let tip, local?.digest != tip.digest { return .ask(.cloudBehind(newest: tip, cloud: nil)) }
            return .ready(SaveDecision(choice: .local))
        }
        if local?.digest == remote.digest {
            if let tip, remote.digest != tip.digest { return .ask(.cloudBehind(newest: tip, cloud: remote)) }
            return .ready(SaveDecision(choice: .local, against: remote.digest))
        }
        guard lineage.knows(remote.digest) else { return .ask(.cloudUnknown(heads: heads, local: local, cloud: remote)) }
        guard let local else {
            if let tip, remote.digest != tip.digest { return .ask(.cloudBehind(newest: tip, cloud: remote)) }
            return .ready(SaveDecision(choice: .cloud, against: remote.digest))
        }
        guard let head = heads.first, lineage.isOnPath(local.digest, to: head), lineage.isOnPath(remote.digest, to: head) else {
            return .ask(.fork(heads: heads, local: local, cloud: remote))
        }
        if remote.digest == head.digest { return .ready(SaveDecision(choice: .cloud, against: remote.digest)) }
        if local.digest == head.digest { return .ready(SaveDecision(choice: .local, against: remote.digest)) }
        return .ask(.cloudBehind(newest: head, cloud: remote))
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
                kept[key, default: []].append(Kept(snapshot: SaveSnapshot(title: title, slot: slot, commit: 0, gameBuild: lineage.version(of: replaced.digest)?.gameBuild ?? "unknown", digest: replaced.digest, taken: replaced.modified, location: location), entry: lineage.version(of: replaced.digest)?.id))
            }
            if decision.choice == .cloud, let replaced = report.local, replaced.digest != report.cloud?.digest {
                let location = storage.folder(.snapshots).appendingPathComponent("\(title)/\(slot.rawValue)/local-\(replaced.digest.rawValue)")
                try await engine.exportLocalSave(of: title, slot: slot, to: location)
                kept[key, default: []].append(Kept(snapshot: SaveSnapshot(title: title, slot: slot, commit: 0, gameBuild: lineage.version(of: replaced.digest)?.gameBuild ?? "unknown", digest: replaced.digest, taken: replaced.modified, location: location), entry: lineage.version(of: replaced.digest)?.id))
            }
        }
        if let chosen, !decision.settles.isEmpty || start == nil {
            let picked = lineage.entries.first { decision.settles.contains($0.id) && $0.digest == chosen } ?? start
            let choiceEntry = SaveLineageEntry(title: title, slot: slot, digest: chosen, parents: decision.settles, device: device, gameBuild: nil, at: Date(), origin: .chosen, source: picked?.id)
            try await append(choiceEntry)
            latest[key] = choiceEntry.id
        }
        guard let folder else { return .localOnly }
        return SavePlan(choice: decision.choice, against: decision.against, cloudFolder: folder)
    }

    public func committed(_ title: TitleID, _ commit: SaveCommit, session: SessionID, gameBuild: GameBuildID) async throws(Reason) {
        let key = Self.key(title, commit.slot)
        let id = SaveLineageEntry.commitID(session: session, slot: commit.slot, number: commit.number)
        guard !recorded.contains(id) else { return }
        let entry = SaveLineageEntry(id: id, title: title, slot: commit.slot, digest: commit.digest, parents: latest[key].map { [$0] } ?? [], device: device, gameBuild: gameBuild, at: commit.at, origin: .played)
        try await append(entry)
        latest[key] = entry.id
        recorded.insert(id)
        let folder = storage.folder(.snapshots).appendingPathComponent("\(title)/\(commit.slot.rawValue)/\(commit.number)")
        do throws(Reason) {
            try await engine.snapshotSave(of: title, slot: commit.slot, commit: commit.number, to: folder)
        } catch where error == .notFound {
            return
        }
        kept[key, default: []].append(Kept(snapshot: SaveSnapshot(title: title, slot: commit.slot, commit: commit.number, gameBuild: gameBuild, digest: commit.digest, taken: commit.at, location: folder), entry: entry.id))
        hub.send(.committed(title, commit))
    }

    public func snapshots(of title: TitleID, slot: UserSlot) async -> [SaveSnapshot] {
        (kept[Self.key(title, slot)] ?? []).map(\.snapshot).sorted { $0.commit < $1.commit }
    }

    public func restore(_ snapshot: SaveSnapshot) async throws(Reason) {
        let source = (kept[Self.key(snapshot.title, snapshot.slot)] ?? []).first { $0.snapshot.location == snapshot.location }?.entry
        _ = try await put(snapshot, origin: .restored, gameBuild: snapshot.gameBuild, source: source)
    }

    public func findSaves(in source: URL, of title: TitleID?) async throws(Reason) -> [FoundSave] {
        try await engine.findSaves(in: source, of: title, staging: storage.folder(.temporary).appendingPathComponent("found-saves", isDirectory: true))
    }

    public func importSave(_ save: FoundSave, of title: TitleID, slot: UserSlot) async throws(Reason) -> SaveVersion? {
        guard await lineage(title, slot).version(of: save.digest) == nil else { return nil }
        try await keepOutsideSave(save.folder, of: title, slot: slot, digest: save.digest, taken: save.saved)
        guard let snapshot = (kept[Self.key(title, slot)] ?? []).first(where: { $0.snapshot.digest == save.digest })?.snapshot else { throw Reason.notFound }
        return try await put(snapshot, origin: .converted, gameBuild: nil, source: nil)
    }

    private func put(_ snapshot: SaveSnapshot, origin: SaveOrigin, gameBuild: GameBuildID?, source: String?) async throws(Reason) -> SaveVersion {
        let key = Self.key(snapshot.title, snapshot.slot)
        let lineage = await lineage(snapshot.title, snapshot.slot)
        let report = try await engine.saveReport(of: snapshot.title, slot: snapshot.slot, cloudFolder: URL(fileURLWithPath: "/"))
        if let replaced = report.local, replaced.digest != snapshot.digest, !(kept[key] ?? []).contains(where: { $0.snapshot.digest == replaced.digest }) {
            let location = storage.folder(.snapshots).appendingPathComponent("\(snapshot.title)/\(snapshot.slot.rawValue)/local-\(replaced.digest.rawValue)")
            try await engine.exportLocalSave(of: snapshot.title, slot: snapshot.slot, to: location)
            kept[key, default: []].append(Kept(snapshot: SaveSnapshot(title: snapshot.title, slot: snapshot.slot, commit: 0, gameBuild: lineage.version(of: replaced.digest)?.gameBuild ?? "unknown", digest: replaced.digest, taken: replaced.modified, location: location), entry: lineage.version(of: replaced.digest)?.id))
        }
        let restored = try await engine.restoreSave(of: snapshot.title, slot: snapshot.slot, from: snapshot.location)
        let entry = SaveLineageEntry(title: snapshot.title, slot: snapshot.slot, digest: restored.digest, parents: latest[key].map { [$0] } ?? [], device: device, gameBuild: gameBuild, at: Date(), origin: origin, source: source)
        try await append(entry)
        latest[key] = entry.id
        await send(snapshot.title, slot: snapshot.slot)
        hub.send(.changed(snapshot.title))
        return restored
    }

    public func keepOutsideSave(_ folder: URL, of title: TitleID, slot: UserSlot, digest: Digest, taken: Date) async throws(Reason) {
        let key = Self.key(title, slot)
        guard !(kept[key] ?? []).contains(where: { $0.snapshot.digest == digest }) else { return }
        let location = storage.folder(.snapshots).appendingPathComponent("\(title)/\(slot.rawValue)/outside-\(digest.rawValue)")
        do {
            try FileManager.default.createDirectory(at: location.deletingLastPathComponent(), withIntermediateDirectories: true)
            try FileManager.default.copyItem(at: folder, to: location)
        } catch {
            throw Reason(error)
        }
        kept[key, default: []].append(Kept(snapshot: SaveSnapshot(title: title, slot: slot, commit: 0, gameBuild: "unknown", digest: digest, taken: taken, location: location), entry: nil))
        hub.send(.changed(title))
    }

    public func sendWaiting() async {
        for (title, slot) in known.sorted(by: { $0.key < $1.key }).map(\.value) { await send(title, slot: slot) }
    }

    private func send(_ title: TitleID, slot: UserSlot) async {
        guard slot.syncsToCloud, case .available = await cloud.status(), let folder = try? await cloud.folder(of: title) else { return }
        let history = await lineage(title, slot)
        guard !history.forked, let tip = history.heads.first, let report = try? await engine.saveReport(of: title, slot: slot, cloudFolder: folder) else { return }
        guard let local = report.local, local.digest == tip.digest, report.cloud?.digest != local.digest else { return }
        _ = try? await engine.sendSave(of: title, slot: slot, cloudFolder: folder)
    }

    public func policy(of title: TitleID) async -> SavePolicy {
        policies[title] ?? .standard(for: title)
    }

    public func setPolicy(_ policy: SavePolicy) async throws(Reason) {
        guard policy.hasValidConsoleUser else { throw .malformed }
        policies[policy.title] = policy
        hub.send(.changed(policy.title))
    }

    public nonisolated func changes() -> AsyncStream<SaveChange> {
        hub.subscribe()
    }

    private struct Kept {
        var snapshot: SaveSnapshot
        var entry: String?
    }

    public func lineage(of title: TitleID, slot: UserSlot) async throws(Reason) -> SaveLineage {
        await lineage(title, slot)
    }

    private func lineage(_ title: TitleID, _ slot: UserSlot) async -> SaveLineage {
        guard slot.syncsToCloud else { return SaveLineage(localHistory[Self.key(title, slot)] ?? []) }
        return (try? await cloud.lineage(of: title, slot: slot)) ?? SaveLineage([])
    }

    private func append(_ entry: SaveLineageEntry) async throws(Reason) {
        known[Self.key(entry.title, entry.slot)] = (entry.title, entry.slot)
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
