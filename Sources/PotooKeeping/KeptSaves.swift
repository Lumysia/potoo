import Foundation
import PotooInterface
import Synchronization

/// The saves of this device's games, whichever engine plays them. A save is worked on by one at a time, and not while its game is played.
package final class KeptSaves: SharedSaves {
    package let places: EngineFolders
    package let calls: any SaveCalls
    package let work = Turns<TitleID>()
    private let played = Mutex<Set<TitleID>>([])

    package convenience init(places: EngineFolders) {
        self.init(places: places, calls: platformSaveCalls(places))
    }

    package init(places: EngineFolders, calls: any SaveCalls) {
        self.places = places
        self.calls = calls
    }

    /// The games that start or run now.
    package func play(_ titles: Set<TitleID>) {
        played.withLock { $0 = titles }
    }

    /// The engine's own lock keeps other processes out, not this one from itself.
    private func alone<T: Sendable>(with title: TitleID, _ body: @escaping @Sendable (any SaveCalls) throws(Reason) -> T) async throws(Reason) -> T {
        try await work.take(title) { () async throws(Reason) in
            guard !played.withLock({ $0.contains(title) }) else { throw Reason.busy }
            return try await call(body)
        }
    }

    private func call<T: Sendable>(_ body: @escaping @Sendable (any SaveCalls) throws(Reason) -> T) async throws(Reason) -> T {
        try await offThePool { [calls] () throws(Reason) in try body(calls) }
    }

    package func hash(of save: URL) -> String? { try? calls.hash(of: save) }

    package func saveReport(of title: TitleID, part: SavePart, cloud: SaveCloudPlace?) async throws(Reason) -> SaveReport {
        try await call { calls throws(Reason) in try calls.report(of: title, part: part, cloud: cloud) }
    }

    package func exportCloudSave(of title: TitleID, part: SavePart, cloud: SaveCloudPlace, expecting digest: Digest, to folder: URL) async throws(Reason) {
        try await call { calls throws(Reason) in try calls.exportCloud(of: title, part: part, cloud: cloud, expecting: digest, to: folder) }
    }

    package func exportLocalSave(of title: TitleID, part: SavePart, to folder: URL) async throws(Reason) {
        try await alone(with: title) { calls throws(Reason) in try calls.exportLocal(of: title, part: part, to: folder) }
    }

    package func sendSave(of title: TitleID, part: SavePart, cloud: SaveCloudPlace, over known: Digest?) async throws(Reason) -> Bool {
        try await alone(with: title) { calls throws(Reason) in try calls.send(of: title, part: part, cloud: cloud, over: known) }
    }

    package func sendCopy(_ copy: URL, of title: TitleID, part: SavePart, cloud: SaveCloudPlace) async throws(Reason) -> Bool {
        try await call { calls throws(Reason) in try calls.send(copy: copy, of: title, part: part, cloud: cloud) }
    }

    package func allowSend(of title: TitleID, part: SavePart, over digest: Digest?, damage: Digest?, in cloud: SaveCloudPlace) async throws(Reason) {
        try await alone(with: title) { calls throws(Reason) in try calls.allowSend(of: title, part: part, over: digest, damage: damage, in: cloud) }
    }

    package func restoreSave(of title: TitleID, part: SavePart, from folder: URL) async throws(Reason) -> SaveVersion {
        try await alone(with: title) { calls throws(Reason) in try calls.restore(of: title, part: part, from: folder) }
    }

    package func eraseSave(of title: TitleID, part: SavePart) async throws(Reason) {
        try await alone(with: title) { calls throws(Reason) in try calls.erase(title, part: part) }
    }

    package func holdDeviceSave(of title: TitleID, for person: PersonRef?, first: PersonRef?) async throws(Reason) {
        guard try await !holdsDeviceSave(of: title, for: person, first: first) else { return }
        try await alone(with: title) { calls throws(Reason) in try calls.holdDevice(title, for: person, first: first) }
    }

    package func holdsDeviceSave(of title: TitleID, for person: PersonRef?, first: PersonRef?) async throws(Reason) -> Bool {
        try await call { calls throws(Reason) in try calls.holdsDevice(title, for: person, first: first) }
    }

    package func findSaves(in source: URL, of title: TitleID?, staging: URL) async throws(Reason) -> [FoundSave] {
        try await call { calls throws(Reason) in
            try SaveFinder(staging: staging, hash: { save throws(Reason) in try calls.hash(of: save) }).find(in: source, of: title)
        }
    }

    package func layOutSaves(_ copies: SaveCopies, in folder: URL) async throws(Reason) {
        try await offThePool { [places] () throws(Reason) in try SaveLayout.write(copies, device: DeviceUID.device(places), in: folder) }
    }

    package func separateSaves(of title: TitleID, kinds: Set<SaveKind>) async throws(Reason) -> JointSave? {
        try await alone(with: title) { calls throws(Reason) in try calls.separate(title, kinds: kinds) }
    }

    package func separateCopy(_ folder: URL, kinds: Set<SaveKind>, into target: URL) async throws(Reason) -> JointSave? {
        try await call { calls throws(Reason) in try calls.separateCopy(folder, kinds: kinds, into: target) }
    }

    package func separateCloudSave(of title: TitleID, kinds: Set<SaveKind>, from folder: URL, slot: UserSlot, into cloud: SaveCloudPlace) async throws(Reason) -> JointSave? {
        try await call { calls throws(Reason) in try calls.separateCloud(title, kinds: kinds, from: folder, slot: slot, into: cloud) }
    }

    package func claimDeviceSave(of title: TitleID, from folder: URL, into cloud: SaveCloudPlace) async throws(Reason) {
        try await call { calls throws(Reason) in try calls.claimDevice(title, from: folder, into: cloud) }
    }

    package func bringSave(_ digest: Digest, of title: TitleID, part: SavePart, from old: SaveCloudPlace, to new: SaveCloudPlace, over known: Digest?) async throws(Reason) -> Bool {
        try await call { calls throws(Reason) in try calls.bring(digest, of: title, part: part, from: old, to: new, over: known) }
    }

    package func tryOut(_ folder: URL) async throws(Reason) {
        try await call { calls throws(Reason) in try calls.tryOut(folder) }
    }

    package func adoptDeviceIdentity(_ identity: String) throws(Reason) {
        guard DeviceUID.valid(identity) else { throw Reason.malformed }
        guard played.withLock(\.isEmpty) else { throw Reason.busy }
        try DeviceUID.adopt(identity.lowercased(), places: places)
    }

    package func digest(ofSave folder: URL) async throws(Reason) -> Digest? {
        try await call { calls throws(Reason) in try calls.hash(of: folder).map { Digest($0) } }
    }

    package func consoleUsers(of plan: SessionPlan) -> [UserSlot: String] {
        DeviceUID.all(of: plan, device: DeviceUID.device(places))
    }

    package func keptTitles() -> [TitleID] {
        ((try? FileManager.default.contentsOfDirectory(atPath: places.titles.path)) ?? []).filter { !$0.hasPrefix(".") }.sorted().map { TitleID($0) }
    }

    package func lastCommit(of title: TitleID) throws(Reason) -> Int {
        let kept = SessionFolder.all(in: places.sessions).compactMap { folder -> Int? in
            guard let facts = folder.readFacts(), facts.title == title else { return nil }
            return folder.history()?.lastCommitNumber
        }
        return max(try CommitNumbers(places.title(title)).last(), kept.max() ?? 0)
    }

    package func recordCommit(_ number: Int, of title: TitleID) throws(Reason) {
        try CommitNumbers(places.title(title)).record(number)
    }
}
