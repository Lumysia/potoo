import Foundation
import PotooInterface
import PotooNxnative

extension GameAppRuntime {
    public func saveReport(of title: TitleID, part: SavePart, cloud: SaveCloudPlace?) async throws(Reason) -> SaveReport {
        try await saves.saveReport(of: title, part: part, cloud: cloud)
    }

    public func exportCloudSave(of title: TitleID, part: SavePart, cloud: SaveCloudPlace, expecting digest: Digest, to folder: URL) async throws(Reason) {
        try await saves.exportCloudSave(of: title, part: part, cloud: cloud, expecting: digest, to: folder)
    }

    public func exportLocalSave(of title: TitleID, part: SavePart, to folder: URL) async throws(Reason) {
        try refuseWhilePlayed(title)
        try await saves.exportLocalSave(of: title, part: part, to: folder)
    }

    public func sendSave(of title: TitleID, part: SavePart, cloud: SaveCloudPlace, over known: Digest?) async throws(Reason) -> Bool {
        try refuseWhilePlayed(title)
        return try await saves.sendSave(of: title, part: part, cloud: cloud, over: known)
    }

    public func restoreSave(of title: TitleID, part: SavePart, from folder: URL) async throws(Reason) -> SaveVersion {
        try refuseWhilePlayed(title)
        return try await saves.restoreSave(of: title, part: part, from: folder)
    }

    public func eraseSave(of title: TitleID, part: SavePart) async throws(Reason) {
        try refuseWhilePlayed(title)
        try await saves.eraseSave(of: title, part: part)
    }

    public func holdDeviceSave(of title: TitleID, for person: PersonRef?, first: PersonRef?) async throws(Reason) {
        guard try await !saves.holdsDeviceSave(of: title, for: person, first: first) else { return }
        try refuseWhilePlayed(title)
        await settleSessions(of: title)
        try await saves.holdDeviceSave(of: title, for: person, first: first)
    }

    public func adoptDeviceIdentity(_ identity: String) async throws(Reason) {
        try await saves.adoptDeviceIdentity(identity)
    }

    public func separateSaves(of build: InstalledBuild) async throws(Reason) -> JointSave? {
        try refuseWhilePlayed(build.title)
        return try await saves.separateSaves(of: build.title, kinds: await saveKinds(of: build))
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

    public func tryOut(_ folder: URL) async throws(Reason) {
        try await saves.tryOut(folder)
    }

    public func bringSave(_ digest: Digest, of title: TitleID, part: SavePart, from old: SaveCloudPlace, to new: SaveCloudPlace, over known: Digest?) async throws(Reason) -> Bool {
        try await saves.bringSave(digest, of: title, part: part, from: old, to: new, over: known)
    }

    public func layOutSaves(_ copies: SaveCopies, in folder: URL) async throws(Reason) {
        guard let outside = games.outsideSaves else { return try await saves.layOutSaves(copies, in: folder) }
        try await offThePool { () throws(Reason) in try copies.lay(as: outside, in: folder) }
    }

    public func findSaves(in source: URL, of title: TitleID?, staging: URL) async throws(Reason) -> [FoundSave] {
        guard let outside = games.outsideSaves else { return try await saves.findSaves(in: source, of: title, staging: staging) }
        var found: [FoundSave] = []
        for save in try await offThePool({ () throws(Reason) in outside.saves(in: source, of: title) }) {
            if let staged = try await save.stage(in: staging, digest: saves.digest) { found.append(staged) }
        }
        return found
    }
}
