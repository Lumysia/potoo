import Foundation
import PotooInterface

public actor FakeSaves: Saves {
    public private(set) var keptBeforeMods: [WorkshopEntryID: [SavePart]] = [:]

    public func keepBeforeMod(_ mod: WorkshopEntryID, of title: TitleID, part: SavePart, build: InstalledBuild) async throws(Reason) {
        if keptBeforeMods[mod]?.contains(part) != true { keptBeforeMods[mod, default: []].append(part) }
    }

    private let engine: FakeEngineRuntime
    private let cloud: any SaveCloud
    private let storage: any AppStorage
    private let device: DeviceRef
    private var people: [UserSlot: PersonRef]
    private var kept: [String: [Kept]] = [:]
    private var localHistory: [String: [SaveLineageEntry]] = [:]
    private var latest: [String: String] = [:]
    private var recorded: Set<String> = []
    private var leftOpen: [String: Set<String>] = [:]
    private var known: [String: (title: TitleID, part: SavePart)] = [:]
    private var policies: [TitleID: SavePolicy] = [:]
    private let hub = EventHub<SaveChange>()

    public init(engine: FakeEngineRuntime, cloud: any SaveCloud, storage: any AppStorage, device: DeviceRef, people: [UserSlot: PersonRef]) {
        self.engine = engine
        self.cloud = cloud
        self.storage = storage
        self.device = device
        self.people = people
    }

    public func parts(of title: TitleID, for slot: UserSlot) async -> [SavePart] {
        let kinds = await engine.kinds(of: title)
        return SaveKind.allCases.filter(kinds.contains).map { SavePart($0, of: slot) }
    }

    public func check(_ title: TitleID, part: SavePart, expected: Digest?) async throws(Reason) -> SaveCheck {
        try await compare(title, part, expected: expected).check
    }

    public func standing(of title: TitleID, part: SavePart, expected: Digest?) async throws(Reason) -> SaveStanding {
        let compared = try await compare(title, part, expected: expected)
        var report = compared.report
        if report == nil { report = try? await engine.saveReport(of: title, part: part, cloud: nil) }
        return SaveStanding(cloud: compared.cloud, folder: compared.folder, local: report?.local, cloudCopy: compared.folder == nil ? nil : report?.cloud, check: compared.check)
    }

    private struct Comparison {
        var cloud: SaveCloudStatus?
        var folder: URL?
        var report: SaveReport?
        var check: SaveCheck
    }

    private func compare(_ title: TitleID, _ part: SavePart, expected: Digest?) async throws(Reason) -> Comparison {
        guard let owner = owner(of: part) else { return Comparison(check: .ready(SaveDecision(choice: .offline))) }
        let status = await cloud.status()
        guard case .available = status else {
            return Comparison(cloud: status, check: .ask(.cloudUnavailable(.cloudUnavailable)))
        }
        let place = try await cloud.place(of: title, people: people, device: people[.primary])
        try await cloud.download(title, at: place)
        let report = try await engine.saveReport(of: title, part: part, cloud: place)
        let lineage = try await cloud.lineage(of: title, owner: owner, as: part)
        return Comparison(cloud: status, folder: place.folder, report: report, check: Self.decide(report, lineage, leftOpen[Self.key(title, part)] ?? [], expected))
    }

    private func owner(of part: SavePart) -> SaveOwner? {
        switch part {
        case .player(let slot): people[slot].map(SaveOwner.person)
        case .device: people[.primary].map(SaveOwner.device)
        }
    }

    private static func decide(_ report: SaveReport, _ lineage: SaveLineage, _ leftOpen: Set<String>, _ expected: Digest?) -> SaveCheck {
        let local = report.local
        let remote = report.cloud
        if let expected, ![local, remote].contains(where: { $0.map { lineage.descends($0.digest, from: expected) } ?? false }) {
            return .ask(.cloudBehind(newest: lineage.version(of: expected), cloud: remote))
        }
        let heads = lineage.heads(without: leftOpen, here: [local, remote])
        if heads.areApart { return .ask(.between(local, remote, heads: heads, in: lineage)) }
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
            return .ask(.between(local, remote, heads: heads, in: lineage))
        }
        if remote.digest == head.digest { return .ready(SaveDecision(choice: .cloud, against: remote.digest)) }
        if local.digest == head.digest { return .ready(SaveDecision(choice: .local, against: remote.digest)) }
        return .ask(.cloudBehind(newest: head, cloud: remote))
    }

    public func plan(_ title: TitleID, playing slot: UserSlot, decisions: [SavePart: SaveDecision]) async throws(Reason) -> SavePlan {
        let offline = decisions[.player(slot)]?.choice == .offline || decisions.values.allSatisfy { $0.choice == .offline }
        let place = offline ? nil : try await cloud.place(of: title, people: people, device: people[.primary])
        var reports: [SavePart: SaveReport] = [:]
        for (part, decision) in decisions {
            let syncing = decision.choice != .offline
            let report = try await engine.saveReport(of: title, part: part, cloud: syncing ? place : nil)
            if place != nil, syncing, report.cloud?.digest != decision.against { throw .cloudChanged }
            if syncing, decision.choice == .cloud, let here = report.local?.digest, let taken = report.cloud?.digest, taken != here,
               await engine.holdsSave(of: title, slot: slot) { throw .saveHeldByMod }
            reports[part] = report
        }
        for (part, decision) in decisions.sorted(by: { $0.key < $1.key }) {
            guard let report = reports[part] else { continue }
            try await begin(title, part, decision, report, in: place)
        }
        guard let place else { return .localOnly }
        return SavePlan(starts: decisions.mapValues { SaveStart(choice: $0.choice, against: $0.against) }, cloud: place)
    }

    private func begin(_ title: TitleID, _ part: SavePart, _ decision: SaveDecision, _ report: SaveReport, in place: SaveCloudPlace?) async throws(Reason) {
        let key = Self.key(title, part)
        let lineage = await lineage(title, part)
        let chosen = decision.choice == .cloud ? report.cloud?.digest : report.local?.digest
        let start = chosen.flatMap { lineage.version(of: $0) }
        latest[key] = start?.id
        leftOpen[key, default: []].formUnion(decision.leavesOpen)
        if let place, decision.choice == .local, let replaced = report.cloud, replaced.digest != report.local?.digest {
            let location = location(title, part, "cloud-\(replaced.digest.rawValue)")
            try await engine.exportCloudSave(of: title, part: part, cloud: place, expecting: replaced.digest, to: location)
            keep(replaced, of: title, part, at: location, lineage)
        }
        if decision.choice == .cloud, let replaced = report.local, replaced.digest != report.cloud?.digest {
            let location = location(title, part, "local-\(replaced.digest.rawValue)")
            try await engine.exportLocalSave(of: title, part: part, to: location)
            keep(replaced, of: title, part, at: location, lineage)
        }
        if let chosen, !decision.settles.isEmpty || start == nil {
            let picked = lineage.entries.first { decision.settles.contains($0.id) && $0.digest == chosen } ?? start
            let choiceEntry = SaveLineageEntry(title: title, part: part, digest: chosen, parents: decision.settles, device: device, gameBuild: nil, at: Date(), origin: .chosen, source: picked?.id)
            try await append(choiceEntry)
            latest[key] = choiceEntry.id
        }
    }

    private func location(_ title: TitleID, _ part: SavePart, _ name: String) -> URL {
        storage.folder(.snapshots).appendingPathComponent("\(title)/\(part.rawValue)/\(name)")
    }

    private func keep(_ version: SaveVersion, of title: TitleID, _ part: SavePart, at location: URL, _ lineage: SaveLineage) {
        let known = lineage.version(of: version.digest)
        kept[Self.key(title, part), default: []].append(Kept(snapshot: SaveSnapshot(title: title, part: part, commit: 0, gameBuild: known?.gameBuild ?? "unknown", digest: version.digest, taken: version.modified, location: location), entry: known?.id))
    }

    public func committed(_ title: TitleID, _ commit: SaveCommit, session: SessionID, gameBuild: GameBuildID) async throws(Reason) {
        let key = Self.key(title, commit.part)
        let id = SaveLineageEntry.commitID(session: session, part: commit.part, number: commit.number)
        guard !recorded.contains(id) else { return }
        let entry = SaveLineageEntry(id: id, title: title, part: commit.part, digest: commit.digest, parents: latest[key].map { [$0] } ?? [], device: device, gameBuild: gameBuild, at: commit.at, origin: .played)
        try await append(entry)
        latest[key] = entry.id
        recorded.insert(id)
        let folder = storage.folder(.snapshots).appendingPathComponent("\(title)/\(commit.part.rawValue)/\(commit.number)")
        do throws(Reason) {
            try await engine.snapshotSave(of: title, part: commit.part, commit: commit.number, to: folder)
        } catch where error == .notFound {
            return
        }
        kept[key, default: []].append(Kept(snapshot: SaveSnapshot(title: title, part: commit.part, commit: commit.number, gameBuild: gameBuild, digest: commit.digest, taken: commit.at, location: folder), entry: entry.id))
        hub.send(.committed(title, commit))
    }

    public func snapshots(of title: TitleID, part: SavePart) async throws(Reason) -> [SaveSnapshot] {
        (kept[Self.key(title, part)] ?? []).map(\.snapshot).sorted { $0.commit < $1.commit }
    }

    public func restore(_ snapshot: SaveSnapshot) async throws(Reason) {
        let source = (kept[Self.key(snapshot.title, snapshot.part)] ?? []).first { $0.snapshot.location == snapshot.location }?.entry
        _ = try await put(snapshot, origin: .restored, gameBuild: snapshot.gameBuild, source: source)
    }

    public func deleteSnapshot(_ snapshot: SaveSnapshot) async throws(Reason) {
        let key = Self.key(snapshot.title, snapshot.part)
        guard let index = kept[key]?.firstIndex(where: { $0.snapshot.location == snapshot.location }) else { throw Reason.notFound }
        kept[key]?.remove(at: index)
        try? FileManager.default.removeItem(at: snapshot.location)
        hub.send(.changed(snapshot.title))
    }

    public func titles() async throws(Reason) -> [TitleID] {
        Set(known.values.map(\.title) + kept.values.joined().map(\.snapshot.title)).sorted { $0.rawValue < $1.rawValue }
    }

    public func export(_ title: TitleID, playedBy name: String, to folder: URL) async throws(Reason) -> Bool {
        let work = storage.folder(.temporary).appendingPathComponent("export-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: work) }
        var copies: [SaveKind: URL] = [:]
        for part in await parts(of: title, for: .primary) {
            guard try await engine.saveReport(of: title, part: part, cloud: nil).local != nil else { continue }
            let copy = work.appendingPathComponent(part.kind.rawValue, isDirectory: true)
            try await engine.exportLocalSave(of: title, part: part, to: copy)
            copies[part.kind] = copy
        }
        guard !copies.isEmpty else { return false }
        try await engine.layOutSaves(SaveCopies(title: title, folders: copies, player: name), in: folder)
        return true
    }

    public func export(_ snapshot: SaveSnapshot, playedBy name: String, to folder: URL) async throws(Reason) {
        try await engine.layOutSaves(SaveCopies(title: snapshot.title, folders: [snapshot.part.kind: snapshot.location], player: name), in: folder)
    }

    public func findSaves(in source: URL, of title: TitleID?) async throws(Reason) -> [FoundSave] {
        try await engine.findSaves(in: source, of: title, staging: storage.folder(.temporary).appendingPathComponent("found-saves", isDirectory: true))
    }

    public func importSave(_ save: FoundSave, of title: TitleID, slot: UserSlot) async throws(Reason) -> SaveVersion? {
        let kinds = await engine.kinds(of: title)
        let part = SavePart(kinds.count == 1 ? kinds.first! : save.kind, of: slot)
        guard await lineage(title, part).version(of: save.digest) == nil else { return nil }
        try await keepOutsideSave(save.folder, of: title, part: part, digest: save.digest, taken: save.saved)
        guard let snapshot = (kept[Self.key(title, part)] ?? []).first(where: { $0.snapshot.digest == save.digest })?.snapshot else { throw Reason.notFound }
        return try await put(snapshot, origin: .converted, gameBuild: nil, source: nil)
    }

    private func put(_ snapshot: SaveSnapshot, origin: SaveOrigin, gameBuild: GameBuildID?, source: String?) async throws(Reason) -> SaveVersion {
        let key = Self.key(snapshot.title, snapshot.part)
        let lineage = await lineage(snapshot.title, snapshot.part)
        let report = try await engine.saveReport(of: snapshot.title, part: snapshot.part, cloud: nil)
        if let replaced = report.local, replaced.digest != snapshot.digest, !(kept[key] ?? []).contains(where: { $0.snapshot.digest == replaced.digest }) {
            let location = location(snapshot.title, snapshot.part, "local-\(replaced.digest.rawValue)")
            try await engine.exportLocalSave(of: snapshot.title, part: snapshot.part, to: location)
            keep(replaced, of: snapshot.title, snapshot.part, at: location, lineage)
        }
        let restored = try await engine.restoreSave(of: snapshot.title, part: snapshot.part, from: snapshot.location)
        let entry = SaveLineageEntry(title: snapshot.title, part: snapshot.part, digest: restored.digest, parents: latest[key].map { [$0] } ?? [], device: device, gameBuild: gameBuild, at: Date(), origin: origin, source: source)
        try await append(entry)
        latest[key] = entry.id
        await send(snapshot.title, snapshot.part)
        hub.send(.changed(snapshot.title))
        return restored
    }

    public func keepOutsideSave(_ folder: URL, of title: TitleID, part: SavePart, digest: Digest, taken: Date) async throws(Reason) {
        let key = Self.key(title, part)
        guard !(kept[key] ?? []).contains(where: { $0.snapshot.digest == digest }) else { return }
        let location = storage.folder(.snapshots).appendingPathComponent("\(title)/\(part.rawValue)/outside-\(digest.rawValue)")
        do {
            try FileManager.default.createDirectory(at: location.deletingLastPathComponent(), withIntermediateDirectories: true)
            try FileManager.default.copyItem(at: folder, to: location)
        } catch {
            throw Reason(error)
        }
        kept[key, default: []].append(Kept(snapshot: SaveSnapshot(title: title, part: part, commit: 0, gameBuild: "unknown", digest: digest, taken: taken, location: location), entry: nil))
        hub.send(.changed(title))
    }

    public func sendWaiting() async {
        for (title, part) in known.sorted(by: { $0.key < $1.key }).map(\.value) { await send(title, part) }
    }

    public func sendWaiting(of title: TitleID) async {
        for (known, part) in known.sorted(by: { $0.key < $1.key }).map(\.value) where known == title { await send(title, part) }
    }

    private func send(_ title: TitleID, _ part: SavePart) async {
        guard owner(of: part) != nil, case .available = await cloud.status(), let place = try? await cloud.place(of: title, people: people, device: people[.primary]) else { return }
        let history = await lineage(title, part)
        guard let report = try? await engine.saveReport(of: title, part: part, cloud: place) else { return }
        let heads = history.heads(without: leftOpen[Self.key(title, part)] ?? [], here: [report.local, report.cloud])
        guard !heads.areApart, let tip = heads.first else { return }
        guard let local = report.local, local.digest == tip.digest, report.cloud?.digest != local.digest else { return }
        _ = try? await engine.sendSave(of: title, part: part, cloud: place)
    }

    public func eraseSaves(of slot: UserSlot) async throws(Reason) {
        let part = SavePart.player(slot)
        for title in known.values.filter({ $0.part == part }).map(\.title) {
            try await engine.eraseSave(of: title, part: part)
            let key = Self.key(title, part)
            known[key] = nil
            kept[key] = nil
            localHistory[key] = nil
            latest[key] = nil
        }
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

    public func lineage(of title: TitleID, part: SavePart) async throws(Reason) -> SaveLineage {
        await lineage(title, part)
    }

    private func lineage(_ title: TitleID, _ part: SavePart) async -> SaveLineage {
        guard let owner = owner(of: part) else { return SaveLineage(localHistory[Self.key(title, part)] ?? []) }
        return (try? await cloud.lineage(of: title, owner: owner, as: part)) ?? SaveLineage([])
    }

    private func append(_ entry: SaveLineageEntry) async throws(Reason) {
        known[Self.key(entry.title, entry.part)] = (entry.title, entry.part)
        guard let owner = owner(of: entry.part) else {
            localHistory[Self.key(entry.title, entry.part), default: []].append(entry)
            return
        }
        try await cloud.append(entry, owner: owner)
    }

    private static func key(_ title: TitleID, _ part: SavePart) -> String {
        "\(title)/\(part.rawValue)"
    }
}
