import Foundation
import PotooInterface

/// The one store of a device's saves, for the runtime of an engine whose games keep theirs as
/// plain files too. A game's save has one history whichever engine plays it, so both engines read
/// and write the same copy and changing engines carries it along.
package protocol SharedSaves: Sendable {
    func saveReport(of title: TitleID, part: SavePart, cloud: SaveCloudPlace?) async throws(Reason) -> SaveReport
    func exportCloudSave(of title: TitleID, part: SavePart, cloud: SaveCloudPlace, expecting digest: Digest, to folder: URL) async throws(Reason)
    func exportLocalSave(of title: TitleID, part: SavePart, to folder: URL) async throws(Reason)
    func restoreSave(of title: TitleID, part: SavePart, from folder: URL) async throws(Reason) -> SaveVersion
    func sendSave(of title: TitleID, part: SavePart, cloud: SaveCloudPlace) async throws(Reason) -> Bool
    /// Lets the next send replace the cloud copy `digest` names, the one a start was decided against.
    func allowSend(of title: TitleID, part: SavePart, over digest: Digest?, in cloud: SaveCloudPlace) async throws(Reason)
    func eraseSave(of title: TitleID, part: SavePart) async throws(Reason)
    func holdDeviceSave(of title: TitleID, for person: PersonRef?, first: PersonRef?) async throws(Reason)
    /// Whether `holdDeviceSave` has nothing to do.
    func holdsDeviceSave(of title: TitleID, for person: PersonRef?, first: PersonRef?) async throws(Reason) -> Bool
    func findSaves(in source: URL, of title: TitleID?, staging: URL) async throws(Reason) -> [FoundSave]
    func separateSaves(of title: TitleID, kinds: Set<SaveKind>) async throws(Reason) -> JointSave?
    func separateCopy(_ folder: URL, kinds: Set<SaveKind>, into target: URL) async throws(Reason) -> JointSave?
    func separateCloudSave(of title: TitleID, kinds: Set<SaveKind>, from folder: URL, slot: UserSlot, into cloud: SaveCloudPlace) async throws(Reason) -> JointSave?
    func claimDeviceSave(of title: TitleID, from folder: URL, into cloud: SaveCloudPlace) async throws(Reason)
    func adoptDeviceIdentity(_ identity: String) async throws(Reason)
    func digest(ofSave folder: URL) async throws(Reason) -> Digest?
    /// The console user id (32 hex digits) a game sees for each slot.
    func consoleUsers(of plan: SessionPlan) async -> [UserSlot: String]
    /// Commits of a game are numbered on across sessions and engines.
    func lastCommit(of title: TitleID) async throws(Reason) -> Int
    func recordCommit(_ number: Int, of title: TitleID) async throws(Reason)
}

extension NxnativeRuntime: SharedSaves {
    package func allowSend(of title: TitleID, part: SavePart, over digest: Digest?, in cloud: SaveCloudPlace) async throws(Reason) {
        let saves = saves
        try await workingOnSave(of: title) { () throws(Reason) in try saves.allowSend(of: title, part: part, over: digest, in: cloud) }
    }

    package func digest(ofSave folder: URL) async throws(Reason) -> Digest? {
        let saves = saves
        return try await offThePool { () throws(Reason) in try saves.hash(of: folder).map { Digest($0) } }
    }

    package func consoleUsers(of plan: SessionPlan) -> [UserSlot: String] {
        DeviceUID.all(of: plan, device: DeviceUID.device(places))
    }

    package func lastCommit(of title: TitleID) throws(Reason) -> Int {
        try lastCommitNumber(of: title)
    }

    package func recordCommit(_ number: Int, of title: TitleID) throws(Reason) {
        try CommitNumbers(places.title(title)).record(number)
    }
}
