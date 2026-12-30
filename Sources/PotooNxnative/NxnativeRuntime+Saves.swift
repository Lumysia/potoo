import Foundation
import PotooInterface
import PotooKeeping

extension NxnativeRuntime {
    public func saveKinds(of build: InstalledBuild) async -> Set<SaveKind> {
        SaveKinds.read(at: GameLayout(folder: build.folder).control)
    }

    /// Both: they share one listener, and no build says which ones its game calls.
    public func onlineServices(of build: InstalledBuild) async -> Set<OnlineService> { [.nex, .npln] }

    public func sharedPlay(of build: InstalledBuild) async -> SharedPlay? {
        (try? Data(contentsOf: GameLayout(folder: build.folder).control)).flatMap { ControlPlay.sharedPlay(in: $0, of: build.title) }
    }

    public func saveReport(of title: TitleID, part: SavePart, cloud: SaveCloudPlace?) async throws(Reason) -> SaveReport {
        try await saves.saveReport(of: title, part: part, cloud: cloud)
    }

    public func exportCloudSave(of title: TitleID, part: SavePart, cloud: SaveCloudPlace, expecting digest: Digest, to folder: URL) async throws(Reason) {
        try await saves.exportCloudSave(of: title, part: part, cloud: cloud, expecting: digest, to: folder)
    }

    public func exportLocalSave(of title: TitleID, part: SavePart, to folder: URL) async throws(Reason) {
        try await saves.exportLocalSave(of: title, part: part, to: folder)
    }

    public func sendSave(of title: TitleID, part: SavePart, cloud: SaveCloudPlace, over known: Digest?) async throws(Reason) -> Bool {
        try await saves.sendSave(of: title, part: part, cloud: cloud, over: known)
    }

    public func snapshotSave(of title: TitleID, part: SavePart, commit: Int, to folder: URL) async throws(Reason) {
        guard let snapshot = snapshotFolder(of: title, part: part, commit: commit) else { throw Reason.notFound.with(["commit": String(commit)]) }
        try await offThePool { () throws(Reason) in try SaveCopy.clone(snapshot, into: folder) }
    }

    private func snapshotFolder(of title: TitleID, part: SavePart, commit: Int) -> URL? {
        if let entry = running.values.first(where: { $0.title == title }), let name = entry.session.history.snapshots[part]?[commit] {
            return entry.folder.snapshots.appendingPathComponent(name)
        }
        for folder in SessionFolder.all(in: places.sessions) {
            guard let facts = folder.readFacts(), facts.title == title, !folder.isAlive, let name = settledHistory(of: folder, facts: facts).snapshots[part]?[commit] else { continue }
            return folder.snapshots.appendingPathComponent(name)
        }
        return nil
    }

    public func restoreSave(of title: TitleID, part: SavePart, from folder: URL) async throws(Reason) -> SaveVersion {
        try await saves.restoreSave(of: title, part: part, from: folder)
    }

    public func eraseSave(of title: TitleID, part: SavePart) async throws(Reason) {
        try await saves.eraseSave(of: title, part: part)
    }

    public func holdDeviceSave(of title: TitleID, for person: PersonRef?, first: PersonRef?) async throws(Reason) {
        try await saves.holdDeviceSave(of: title, for: person, first: first)
    }

    public func findSaves(in source: URL, of title: TitleID?, staging: URL) async throws(Reason) -> [FoundSave] {
        try await saves.findSaves(in: source, of: title, staging: staging)
    }

    public func layOutSaves(_ copies: SaveCopies, in folder: URL) async throws(Reason) {
        try await saves.layOutSaves(copies, in: folder)
    }

    public func separateSaves(of build: InstalledBuild) async throws(Reason) -> JointSave? {
        try await saves.separateSaves(of: build.title, kinds: await saveKinds(of: build))
    }

    public func separateCopy(_ folder: URL, of build: InstalledBuild, into target: URL) async throws(Reason) -> JointSave? {
        try await saves.separateCopy(folder, kinds: await saveKinds(of: build), into: target)
    }

    public func separateCloudSave(of build: InstalledBuild, from folder: URL, slot: UserSlot, into cloud: SaveCloudPlace) async throws(Reason) -> JointSave? {
        try await saves.separateCloudSave(of: build.title, kinds: await saveKinds(of: build), from: folder, slot: slot, into: cloud)
    }

    public func claimDeviceSave(of title: TitleID, from folder: URL, into cloud: SaveCloudPlace) async throws(Reason) {
        try await saves.claimDeviceSave(of: title, from: folder, into: cloud)
    }

    public func bringSave(_ digest: Digest, of title: TitleID, part: SavePart, from old: SaveCloudPlace, to new: SaveCloudPlace, over known: Digest?) async throws(Reason) -> Bool {
        try await saves.bringSave(digest, of: title, part: part, from: old, to: new, over: known)
    }

    public func tryOut(_ folder: URL) async throws(Reason) {
        try await saves.tryOut(folder)
    }

    public func adoptDeviceIdentity(_ identity: String) async throws(Reason) {
        try saves.adoptDeviceIdentity(identity)
    }
}
