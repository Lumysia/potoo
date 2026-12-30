import Foundation
import PotooInterface

/// What it takes to settle one save of a game with the cloud.
package protocol PlacedSaves: Sendable {
    func saveReport(of title: TitleID, part: SavePart, cloud: SaveCloudPlace?) async throws(Reason) -> SaveReport
    func exportCloudSave(of title: TitleID, part: SavePart, cloud: SaveCloudPlace, expecting digest: Digest, to folder: URL) async throws(Reason)
    func exportLocalSave(of title: TitleID, part: SavePart, to folder: URL) async throws(Reason)
    func restoreSave(of title: TitleID, part: SavePart, from folder: URL) async throws(Reason) -> SaveVersion
    func allowSend(of title: TitleID, part: SavePart, over digest: Digest?, damage: Digest?, in cloud: SaveCloudPlace) async throws(Reason)
}

package protocol SharedSaves: PlacedSaves {
    func sendSave(of title: TitleID, part: SavePart, cloud: SaveCloudPlace, over known: Digest?) async throws(Reason) -> Bool
    /// Sends a copy of the save, so a game may have the save itself open.
    func sendCopy(_ copy: URL, of title: TitleID, part: SavePart, cloud: SaveCloudPlace) async throws(Reason) -> Bool
    func eraseSave(of title: TitleID, part: SavePart) async throws(Reason)
    func holdDeviceSave(of title: TitleID, for person: PersonRef?, first: PersonRef?) async throws(Reason)
    func holdsDeviceSave(of title: TitleID, for person: PersonRef?, first: PersonRef?) async throws(Reason) -> Bool
    func findSaves(in source: URL, of title: TitleID?, staging: URL) async throws(Reason) -> [FoundSave]
    func layOutSaves(_ copies: SaveCopies, in folder: URL) async throws(Reason)
    func separateSaves(of title: TitleID, kinds: Set<SaveKind>) async throws(Reason) -> JointSave?
    func separateCopy(_ folder: URL, kinds: Set<SaveKind>, into target: URL) async throws(Reason) -> JointSave?
    func separateCloudSave(of title: TitleID, kinds: Set<SaveKind>, from folder: URL, slot: UserSlot, into cloud: SaveCloudPlace) async throws(Reason) -> JointSave?
    func claimDeviceSave(of title: TitleID, from folder: URL, into cloud: SaveCloudPlace) async throws(Reason)
    func tryOut(_ folder: URL) async throws(Reason)
    func bringSave(_ digest: Digest, of title: TitleID, part: SavePart, from old: SaveCloudPlace, to new: SaveCloudPlace, over known: Digest?) async throws(Reason) -> Bool
    func adoptDeviceIdentity(_ identity: String) async throws(Reason)
    func digest(ofSave folder: URL) async throws(Reason) -> Digest?
    func consoleUsers(of plan: SessionPlan) async -> [UserSlot: String]
    /// The games that have or had a save here, whichever engine plays them.
    func keptTitles() async -> [TitleID]
    func lastCommit(of title: TitleID) async throws(Reason) -> Int
    func recordCommit(_ number: Int, of title: TitleID) async throws(Reason)
}

/// The saves of a game that is starting, for the start itself: everyone else is kept out already.
package struct StartingSaves: PlacedSaves {
    private let calls: any SaveCalls

    package init(calls: any SaveCalls) {
        self.calls = calls
    }

    package func saveReport(of title: TitleID, part: SavePart, cloud: SaveCloudPlace?) async throws(Reason) -> SaveReport {
        try await offThePool { [calls] () throws(Reason) in try calls.report(of: title, part: part, cloud: cloud) }
    }

    package func exportCloudSave(of title: TitleID, part: SavePart, cloud: SaveCloudPlace, expecting digest: Digest, to folder: URL) async throws(Reason) {
        try await offThePool { [calls] () throws(Reason) in try calls.exportCloud(of: title, part: part, cloud: cloud, expecting: digest, to: folder) }
    }

    package func exportLocalSave(of title: TitleID, part: SavePart, to folder: URL) async throws(Reason) {
        try await offThePool { [calls] () throws(Reason) in try calls.exportLocal(of: title, part: part, to: folder) }
    }

    package func restoreSave(of title: TitleID, part: SavePart, from folder: URL) async throws(Reason) -> SaveVersion {
        try await offThePool { [calls] () throws(Reason) in try calls.restore(of: title, part: part, from: folder) }
    }

    package func allowSend(of title: TitleID, part: SavePart, over digest: Digest?, damage: Digest?, in cloud: SaveCloudPlace) async throws(Reason) {
        try await offThePool { [calls] () throws(Reason) in try calls.allowSend(of: title, part: part, over: digest, damage: damage, in: cloud) }
    }
}
