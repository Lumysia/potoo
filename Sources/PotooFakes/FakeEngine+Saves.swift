import Foundation
import PotooInterface

public struct FakeJointSave: Sendable {
    public var parts: [SaveKind: Data]

    public init(_ parts: [SaveKind: Data]) {
        self.parts = parts
    }

    public var digest: Digest {
        FakeDigest.of(SaveKind.allCases.compactMap { parts[$0] }.reduce(Data(), +))
    }

    func joint(modified: Date, device: DeviceRef?) -> JointSave {
        JointSave(digest: digest, parts: parts.mapValues { SaveVersion(digest: FakeDigest.of($0), modified: modified, device: device) })
    }
}

extension FakeEngineRuntime {
    public func saveKinds(of build: InstalledBuild) async -> Set<SaveKind> {
        kinds(of: build.title)
    }

    func kinds(of title: TitleID) -> Set<SaveKind> {
        kinds[title] ?? [.player]
    }

    public func setSaveKinds(_ kinds: Set<SaveKind>, of title: TitleID) {
        self.kinds[title] = kinds
    }

    public func saveReport(of title: TitleID, part: SavePart, cloud place: SaveCloudPlace?) async throws(Reason) -> SaveReport {
        let local = local(Self.key(title, part))
        var stored: SaveVersion?, damage: Digest?
        if let cloud = cloud(place), let owner = place?.owner(of: part) {
            stored = await cloud.stored(title, owner: owner)?.version
            damage = await cloud.damage(of: title, owner: owner)
        }
        return SaveReport(local: local?.version, cloud: stored, agreed: base(Self.key(title, part), part, in: place)?.digest, cloudDamage: damage)
    }

    public func sendSave(of title: TitleID, part: SavePart, cloud place: SaveCloudPlace, over known: Digest?) async throws(Reason) -> Bool {
        let key = Self.key(title, part)
        try await whileNotRunning(title)
        guard let owner = place.owner(of: part), let cloud = cloud(place), provisional[key] == nil, let save = saves[key] else { return true }
        let base = base(key, part, in: place) ?? SyncBase(save: place.saves[part], digest: known)
        guard base.digest != save.version.digest else { return await cloud.stored(title, owner: owner)?.version.digest == save.version.digest }
        guard await cloud.replace(title, owner: owner, ifCurrent: base.digest, damage: base.damage, with: save.data, version: save.version) else { return false }
        bases[key] = SyncBase(save: place.saves[part], digest: save.version.digest)
        pending.remove(key)
        return true
    }

    public func snapshotSave(of title: TitleID, part: SavePart, commit: Int, to folder: URL) async throws(Reason) {
        guard let data = committed[Self.key(title, part)]?[commit] else { throw .notFound }
        try Self.write(data, to: folder)
    }

    public func exportCloudSave(of title: TitleID, part: SavePart, cloud place: SaveCloudPlace, expecting digest: Digest, to folder: URL) async throws(Reason) {
        try await cloudExport?()
        guard let owner = place.owner(of: part), let stored = await cloud(place)?.stored(title, owner: owner) else { throw .notFound }
        guard stored.version.digest == digest else { throw .cloudChanged }
        try Self.write(stored.data, to: folder)
    }

    public func exportLocalSave(of title: TitleID, part: SavePart, to folder: URL) async throws(Reason) {
        guard let save = local(Self.key(title, part)) else { throw .notFound }
        try Self.write(save.data, to: folder)
    }

    public func restoreSave(of title: TitleID, part: SavePart, from folder: URL) async throws(Reason) -> SaveVersion {
        try await whileNotRunning(title)
        guard let data = Self.contents(of: folder.appendingPathComponent("save")) else { throw .notFound }
        let key = Self.key(title, part)
        let version = SaveVersion(digest: FakeDigest.of(data), modified: Date(), device: device)
        saves[key] = StoredSave(version: version, data: data, commits: saves[key]?.commits ?? 0)
        pending.insert(key)
        return version
    }

    public func eraseSave(of title: TitleID, part: SavePart) async throws(Reason) {
        try await whileNotRunning(title)
        let key = Self.key(title, part)
        saves[key] = nil
        committed[key] = nil
        bases[key] = nil
        provisional[key] = nil
        pending.remove(key)
    }

    /// What this device and one save of the cloud last agreed on.
    struct SyncBase {
        var save: SaveCloudPlace.Save?
        var digest: Digest?
        var damage: Digest?
    }

    private func base(_ key: String, _ part: SavePart, in place: SaveCloudPlace?) -> SyncBase? {
        bases[key].flatMap { $0.save == place?.saves[part] ? $0 : nil }
    }

    struct ParkedSave {
        var save: StoredSave?
        var base: SyncBase?
        var isPending: Bool
        var provisional: Fallback?
    }

    public func holdDeviceSave(of title: TitleID, for person: PersonRef?, first: PersonRef?) async throws(Reason) {
        let holder = holders[title] ?? first?.rawValue ?? "", next = person?.rawValue ?? ""
        guard holder != next else {
            holders[title] = holder
            return
        }
        try await whileNotRunning(title)
        let key = Self.key(title, .device)
        parked["\(key)/\(holder)"] = ParkedSave(save: saves[key], base: bases[key], isPending: pending.contains(key), provisional: provisional[key])
        let held = parked.removeValue(forKey: "\(key)/\(next)")
        saves[key] = held?.save
        bases[key] = held?.base
        provisional[key] = held?.provisional
        if held?.isPending == true { pending.insert(key) } else { pending.remove(key) }
        holders[title] = next
    }

    public func separateSaves(of build: InstalledBuild) async throws(Reason) -> JointSave? {
        try await whileNotRunning(build.title)
        guard let held = joint[build.title] else { return nil }
        for (kind, data) in held.parts where saves[Self.key(build.title, SavePart(kind, of: .primary))] == nil && (kind == .player || holders[build.title] == nil) {
            setLocalSave(data, of: build.title, part: SavePart(kind, of: .primary))
            pending.insert(Self.key(build.title, SavePart(kind, of: .primary)))
        }
        return held.joint(modified: Date(), device: device)
    }

    public func separateCopy(_ folder: URL, of build: InstalledBuild, into target: URL) async throws(Reason) -> JointSave? {
        let kinds = kinds(of: build.title)
        var held = FakeJointSave([:])
        for kind in kinds {
            let name = kind == .device && kinds.count > 1 ? "save_device" : "save"
            guard let data = Self.contents(of: folder.appendingPathComponent(name)) else { continue }
            try Self.write(data, to: target.appendingPathComponent(kind.rawValue, isDirectory: true))
            held.parts[kind] = data
        }
        return held.parts.isEmpty ? nil : held.joint(modified: Date(), device: device)
    }

    public func separateCloudSave(of build: InstalledBuild, from folder: URL, slot: UserSlot, into place: SaveCloudPlace) async throws(Reason) -> JointSave? {
        guard let cloud = cloud(place), let held = await cloud.jointSave(of: build.title) else { return nil }
        let joint = held.joint(modified: Date(), device: nil)
        for (kind, data) in held.parts {
            guard let owner = place.owner(of: SavePart(kind, of: slot)), let version = joint.parts[kind] else { continue }
            _ = await cloud.replace(build.title, owner: owner, ifCurrent: nil, with: data, version: version)
        }
        return joint
    }

    public func claimDeviceSave(of title: TitleID, from folder: URL, into place: SaveCloudPlace) async throws(Reason) {
        guard let cloud = cloud(place), let held = await cloud.unownedDevice(of: title), let owner = place.owner(of: .device) else { return }
        _ = await cloud.replace(title, owner: owner, ifCurrent: nil, with: held, version: SaveVersion(digest: FakeDigest.of(held), modified: Date()))
    }

    public func tryOut(_ folder: URL) async throws(Reason) {}

    public func bringSave(_ digest: Digest, of title: TitleID, part: SavePart, from old: SaveCloudPlace, to new: SaveCloudPlace, over known: Digest?) async throws(Reason) -> Bool {
        guard let owner = old.owner(of: part), let save = await cloud(old)?.stored(title, owner: owner), save.version.digest == digest else { throw .cloudChanged }
        return await cloud(new)?.replace(title, owner: owner, ifCurrent: known, with: save.data, version: save.version) ?? false
    }

    /// Another cloud a player here can change to.
    public func use(_ cloud: FakeSaveCloud) {
        clouds.append(cloud)
    }

    private func cloud(_ place: SaveCloudPlace?) -> FakeSaveCloud? {
        place.flatMap { place in clouds.first { $0.holds(place) } }
    }

    public func onCloudExport(_ act: (@Sendable () async throws(Reason) -> Void)?) {
        cloudExport = act
    }

    public func setJointSave(_ save: FakeJointSave, of title: TitleID) {
        joint[title] = save
    }

    public func setLocalSave(_ data: Data, of title: TitleID, part: SavePart = .player(.primary), modified: Date = Date()) {
        let key = Self.key(title, part)
        saves[key] = StoredSave(version: SaveVersion(digest: FakeDigest.of(data), modified: modified, device: device), data: data, commits: saves[key]?.commits ?? 0)
    }

    public func localSaveData(of title: TitleID, part: SavePart = .player(.primary)) -> Data? {
        saves[Self.key(title, part)]?.data
    }

    func beginSaves(_ plan: SessionPlan) async throws(Reason) {
        let title = plan.build.title
        if let place = plan.saves.cloud, let cloud = cloud(place) {
            for (part, start) in plan.saves.starts where start.choice != .offline {
                guard let owner = place.owner(of: part) else { continue }
                guard await cloud.stored(title, owner: owner)?.version.digest == start.against, await cloud.damage(of: title, owner: owner) == start.cloudDamage else { throw .cloudChanged }
            }
        }
        for part in [SavePart.device] + UserSlot.allCases.map(SavePart.player) {
            let key = Self.key(title, part)
            if let fallback = provisional.removeValue(forKey: key) { saves[key] = fallback.save }
        }
        for (part, start) in plan.saves.starts {
            let key = Self.key(title, part)
            bases[key] = SyncBase(save: plan.saves.cloud?.saves[part], digest: start.against, damage: start.cloudDamage)
            if start.choice == .local, saves[key]?.version.digest != start.against { pending.insert(key) }
            guard start.choice == .cloud, let owner = plan.saves.cloud?.owner(of: part), let stored = await cloud(plan.saves.cloud)?.stored(title, owner: owner) else { continue }
            saves[key] = StoredSave(version: stored.version, data: stored.data, commits: saves[key]?.commits ?? 0)
            pending.remove(key)
        }
    }

    func commit(_ data: Data, part: SavePart?, plan: SessionPlan, playable: Bool, log: ReplayLog<EngineEvent>) async -> SaveCommit? {
        guard !log.isFinished, evidence[plan.id]?.ended == nil else { return nil }
        let title = plan.build.title
        let part = part ?? (kinds(of: title) == [.device] ? .device : .player(plan.userSlot))
        let key = Self.key(title, part)
        if !playable, provisional[key] == nil {
            provisional[key] = Fallback(save: saves[key])
        }
        let number = (saves[key]?.commits ?? 0) + 1
        let version = SaveVersion(digest: FakeDigest.of(data), modified: Date(), device: device)
        saves[key] = StoredSave(version: version, data: data, commits: number)
        committed[key, default: [:]][number] = data
        pending.insert(key)
        let commit = SaveCommit(part: part, number: number, digest: version.digest, at: version.modified)
        record(.saveCommitted(commit), of: plan.id)
        log.append(.saveCommitted(commit))
        if playable { await uploadPending(plan) }
        return commit
    }

    func reachedFirstFrame(_ plan: SessionPlan) async {
        for part in [SavePart.device] + UserSlot.allCases.map(SavePart.player) { provisional[Self.key(plan.build.title, part)] = nil }
        await uploadPending(plan)
    }

    private func uploadPending(_ plan: SessionPlan) async {
        let title = plan.build.title
        guard let place = plan.saves.cloud, let cloud = cloud(place) else { return }
        let parts = kinds(of: title) == [.device] ? [SavePart.device] : UserSlot.allCases.map(SavePart.player)
        for part in parts where plan.saves.starts[part]?.choice != .offline {
            let key = Self.key(title, part)
            guard pending.contains(key), let save = saves[key], let owner = place.owner(of: part) else { continue }
            let base = base(key, part, in: place)
            guard await cloud.replace(title, owner: owner, ifCurrent: base?.digest, damage: base?.damage, with: save.data, version: save.version) else { continue }
            bases[key] = SyncBase(save: place.saves[part], digest: save.version.digest)
            pending.remove(key)
        }
    }

    private func local(_ key: String) -> StoredSave? {
        if let fallback = provisional[key] { return fallback.save }
        return saves[key]
    }

    private func whileNotRunning(_ title: TitleID) async throws(Reason) {
        for session in sessions.values where session.plan.build.title == title {
            if await session.isRunning { throw .busy }
        }
    }

    private static func write(_ data: Data, to folder: URL) throws(Reason) {
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try data.write(to: folder.appendingPathComponent("save"))
        } catch {
            throw Reason(error)
        }
    }

    private static func key(_ title: TitleID, _ part: SavePart) -> String {
        "\(title)/\(part.rawValue)"
    }
}
