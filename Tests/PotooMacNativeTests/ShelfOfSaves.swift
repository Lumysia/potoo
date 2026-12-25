import Foundation
import PotooInterface
import PotooNxnative
import Synchronization

/// The shared store with a save's text as its digest.
final class ShelfOfSaves: SharedSaves {
    struct Shelf {
        var here: [SavePart: String] = [:]
        var cloud: [SavePart: String] = [:]
        var allowed: [SavePart: String?] = [:]
        var commit = 0
    }

    let shelf = Mutex(Shelf())
    static let file = "progress.sav"
    static let users: [UserSlot: String] = Dictionary(uniqueKeysWithValues: UserSlot.allCases.map { ($0, String(repeating: "\($0.rawValue)", count: 32)) })

    var here: [SavePart: String] { shelf.withLock { $0.here } }
    var cloud: [SavePart: String] { shelf.withLock { $0.cloud } }

    static func text(in save: URL) -> String? {
        try? String(contentsOf: save.appendingPathComponent(file), encoding: .utf8)
    }

    private static func write(_ text: String, to folder: URL) throws(Reason) {
        do {
            let save = SaveCopy.save(in: folder)
            try FileManager.default.createDirectory(at: save, withIntermediateDirectories: true)
            try Data(text.utf8).write(to: save.appendingPathComponent(file))
        } catch {
            throw Reason(error)
        }
    }

    private static func version(_ text: String?) -> SaveVersion? {
        text.map { SaveVersion(digest: Digest($0), modified: .distantPast) }
    }

    func saveReport(of title: TitleID, part: SavePart, cloud: SaveCloudPlace?) async throws(Reason) -> SaveReport {
        shelf.withLock { SaveReport(local: Self.version($0.here[part]), cloud: cloud == nil ? nil : Self.version($0.cloud[part])) }
    }

    func exportCloudSave(of title: TitleID, part: SavePart, cloud: SaveCloudPlace, expecting digest: Digest, to folder: URL) async throws(Reason) {
        guard let text = self.cloud[part], digest.rawValue == text else { throw Reason.cloudChanged }
        try Self.write(text, to: folder)
    }

    func exportLocalSave(of title: TitleID, part: SavePart, to folder: URL) async throws(Reason) {
        guard let text = here[part] else { throw Reason.notFound }
        try Self.write(text, to: folder)
    }

    func restoreSave(of title: TitleID, part: SavePart, from folder: URL) async throws(Reason) -> SaveVersion {
        guard let text = Self.text(in: SaveCopy.save(in: folder)) else { throw Reason.damagedFile }
        shelf.withLock { $0.here[part] = text }
        return SaveVersion(digest: Digest(text), modified: .distantPast)
    }

    func sendSave(of title: TitleID, part: SavePart, cloud: SaveCloudPlace) async throws(Reason) -> Bool {
        shelf.withLock { shelf in
            guard let allowed = shelf.allowed[part], allowed == shelf.cloud[part] else { return false }
            shelf.cloud[part] = shelf.here[part]
            shelf.allowed[part] = shelf.here[part]
            return true
        }
    }

    func allowSend(of title: TitleID, part: SavePart, over digest: Digest?, in cloud: SaveCloudPlace) async throws(Reason) {
        shelf.withLock { $0.allowed[part] = .some(digest?.rawValue) }
    }

    func digest(ofSave folder: URL) async throws(Reason) -> Digest? { Self.text(in: folder).map { Digest($0) } }
    func consoleUsers(of plan: SessionPlan) async -> [UserSlot: String] { Self.users }
    func lastCommit(of title: TitleID) async throws(Reason) -> Int { shelf.withLock { $0.commit } }
    func recordCommit(_ number: Int, of title: TitleID) async throws(Reason) { shelf.withLock { $0.commit = max($0.commit, number) } }
    func eraseSave(of title: TitleID, part: SavePart) async throws(Reason) { shelf.withLock { $0.here[part] = nil } }
    func findSaves(in source: URL, of title: TitleID?, staging: URL) async throws(Reason) -> [FoundSave] { [] }
    func separateSaves(of title: TitleID, kinds: Set<SaveKind>) async throws(Reason) -> JointSave? { nil }
    func separateCopy(_ folder: URL, kinds: Set<SaveKind>, into target: URL) async throws(Reason) -> JointSave? { nil }
    func separateCloudSave(of title: TitleID, kinds: Set<SaveKind>, from folder: URL, slot: UserSlot, into cloud: SaveCloudPlace) async throws(Reason) -> JointSave? { nil }
    func claimDeviceSave(of title: TitleID, from folder: URL, into cloud: SaveCloudPlace) async throws(Reason) {}
    func adoptDeviceIdentity(_ identity: String) async throws(Reason) {}
}
