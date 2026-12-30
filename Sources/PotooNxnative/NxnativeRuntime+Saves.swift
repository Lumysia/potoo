import Foundation
import PotooInterface

extension NxnativeRuntime {
    public func saveKinds(of build: InstalledBuild) async -> Set<SaveKind> {
        SaveKinds.read((try? Data(contentsOf: GameLayout(folder: build.folder).control)) ?? Data())
    }

    /// Both: they share one listener, and no build says which ones its game calls.
    public func onlineServices(of build: InstalledBuild) async -> Set<OnlineService> { [.nex, .npln] }

    public func sharedPlay(of build: InstalledBuild) async -> SharedPlay? {
        (try? Data(contentsOf: GameLayout(folder: build.folder).control)).flatMap { ControlPlay.sharedPlay(in: $0, of: build.title) }
    }

    public func saveReport(of title: TitleID, part: SavePart, cloud: SaveCloudPlace?) async throws(Reason) -> SaveReport {
        let saves = saves
        return try await offThePool { () throws(Reason) in try saves.report(of: title, part: part, cloud: cloud) }
    }

    public func exportCloudSave(of title: TitleID, part: SavePart, cloud: SaveCloudPlace, expecting digest: Digest, to folder: URL) async throws(Reason) {
        let saves = saves
        try await offThePool { () throws(Reason) in try saves.exportCloud(of: title, part: part, cloud: cloud, expecting: digest, to: folder) }
    }

    public func exportLocalSave(of title: TitleID, part: SavePart, to folder: URL) async throws(Reason) {
        let saves = saves
        try await workingOnSave(of: title) { () throws(Reason) in try saves.exportLocal(of: title, part: part, to: folder) }
    }

    public func sendSave(of title: TitleID, part: SavePart, cloud: SaveCloudPlace, over known: Digest?) async throws(Reason) -> Bool {
        let saves = saves
        return try await workingOnSave(of: title) { () throws(Reason) in try saves.send(of: title, part: part, cloud: cloud, over: known) }
    }

    public func snapshotSave(of title: TitleID, part: SavePart, commit: Int, to folder: URL) async throws(Reason) {
        guard let snapshot = snapshotFolder(of: title, part: part, commit: commit) else { throw Reason.notFound.with(["commit": String(commit)]) }
        try await offThePool { () throws(Reason) in try SaveCopy.clone(snapshot, into: folder) }
    }

    private func snapshotFolder(of title: TitleID, part: SavePart, commit: Int) -> URL? {
        if let entry = running.values.first(where: { $0.title == title }), let name = entry.session.history.snapshots[part]?[commit] {
            return entry.folder.snapshots.appendingPathComponent(name)
        }
        for folder in sessionFolders() {
            guard let facts = folder.readFacts(), facts.title == title, !folder.isAlive, let name = settledHistory(of: folder, facts: facts).snapshots[part]?[commit] else { continue }
            return folder.snapshots.appendingPathComponent(name)
        }
        return nil
    }

    public func restoreSave(of title: TitleID, part: SavePart, from folder: URL) async throws(Reason) -> SaveVersion {
        let saves = saves
        return try await workingOnSave(of: title) { () throws(Reason) in try saves.restore(of: title, part: part, from: folder) }
    }

    public func eraseSave(of title: TitleID, part: SavePart) async throws(Reason) {
        let saves = saves
        try await workingOnSave(of: title) { () throws(Reason) in try saves.erase(title, part: part) }
    }

    public func holdDeviceSave(of title: TitleID, for person: PersonRef?, first: PersonRef?) async throws(Reason) {
        guard try await !holdsDeviceSave(of: title, for: person, first: first) else { return }
        let saves = saves
        try await workingOnSave(of: title) { () throws(Reason) in try saves.holdDevice(title, for: person, first: first) }
    }

    package func holdsDeviceSave(of title: TitleID, for person: PersonRef?, first: PersonRef?) async throws(Reason) -> Bool {
        let saves = saves
        return try await offThePool { () throws(Reason) in try saves.holdsDevice(title, for: person, first: first) }
    }

    public func findSaves(in source: URL, of title: TitleID?, staging: URL) async throws(Reason) -> [FoundSave] {
        let saves = saves
        return try await offThePool { () throws(Reason) in
            try SaveFinder(staging: staging, hash: { save throws(Reason) in try saves.hash(of: save) }).find(in: source, of: title)
        }
    }

    public func layOutSaves(_ copies: SaveCopies, in folder: URL) async throws(Reason) {
        let places = places
        try await offThePool { () throws(Reason) in try SaveLayout.write(copies, device: DeviceUID.device(places), in: folder) }
    }

    public func separateSaves(of build: InstalledBuild) async throws(Reason) -> JointSave? {
        try await separateSaves(of: build.title, kinds: await saveKinds(of: build))
    }

    package func separateSaves(of title: TitleID, kinds: Set<SaveKind>) async throws(Reason) -> JointSave? {
        let saves = saves
        return try await workingOnSave(of: title) { () throws(Reason) in try saves.separate(title, kinds: kinds) }
    }

    public func separateCopy(_ folder: URL, of build: InstalledBuild, into target: URL) async throws(Reason) -> JointSave? {
        try await separateCopy(folder, kinds: await saveKinds(of: build), into: target)
    }

    package func separateCopy(_ folder: URL, kinds: Set<SaveKind>, into target: URL) async throws(Reason) -> JointSave? {
        let saves = saves
        return try await offThePool { () throws(Reason) in try saves.separateCopy(folder, kinds: kinds, into: target) }
    }

    public func separateCloudSave(of build: InstalledBuild, from folder: URL, slot: UserSlot, into cloud: SaveCloudPlace) async throws(Reason) -> JointSave? {
        try await separateCloudSave(of: build.title, kinds: await saveKinds(of: build), from: folder, slot: slot, into: cloud)
    }

    package func separateCloudSave(of title: TitleID, kinds: Set<SaveKind>, from folder: URL, slot: UserSlot, into cloud: SaveCloudPlace) async throws(Reason) -> JointSave? {
        let saves = saves
        return try await offThePool { () throws(Reason) in try saves.separateCloud(title, kinds: kinds, from: folder, slot: slot, into: cloud) }
    }

    public func claimDeviceSave(of title: TitleID, from folder: URL, into cloud: SaveCloudPlace) async throws(Reason) {
        let saves = saves
        try await offThePool { () throws(Reason) in try saves.claimDevice(title, from: folder, into: cloud) }
    }

    public func bringSave(_ digest: Digest, of title: TitleID, part: SavePart, from old: SaveCloudPlace, to new: SaveCloudPlace, over known: Digest?) async throws(Reason) -> Bool {
        let saves = saves
        return try await offThePool { () throws(Reason) in try saves.bring(digest, of: title, part: part, from: old, to: new, over: known) }
    }

    var saveHash: (URL) -> String? {
        let saves = saves
        return { save in try? saves.hash(of: save) }
    }
    /// Whether the engine can keep saves in a folder the player picked; throws `saveFolderUnfit` when not.
    public func tryOut(_ folder: URL) async throws(Reason) {
        let saves = saves
        try await offThePool { () throws(Reason) in try saves.tryOut(folder) }
    }
}
