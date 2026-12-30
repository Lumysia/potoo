import Foundation
import PotooInterface
import PotooKeeping
import PotooNxnative
import Synchronization

package final class ShelfOfSaves: SharedSaves {
    package struct Shelf {
        package var here: [SavePart: String] = [:]
        package var cloud: [SavePart: String] = [:]
        package var allowed: [SavePart: String?] = [:]
        /// What other games keep: the folders of their saves, each with a text.
        package var others: [TitleID: [String: String]] = [:]
        package var commit = 0
        package var holder: PersonRef?
        package var parked: [[SavePart: String]] = []
    }

    package let shelf = Mutex(Shelf())

    package init() {}

    package static let file = "progress.sav"
    package static let users: [UserSlot: String] = Dictionary(uniqueKeysWithValues: UserSlot.allCases.map { ($0, "0a1b2c3d4e5f607178626c000000000\($0.rawValue)") })

    package var here: [SavePart: String] { shelf.withLock { $0.here } }
    package var cloud: [SavePart: String] { shelf.withLock { $0.cloud } }

    package static func text(in save: URL) -> String? {
        try? String(contentsOf: save.appendingPathComponent(file), encoding: .utf8)
    }

    static func write(_ text: String, to folder: URL) throws(Reason) {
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

    package func saveReport(of title: TitleID, part: SavePart, cloud: SaveCloudPlace?) async throws(Reason) -> SaveReport {
        shelf.withLock { SaveReport(local: Self.version($0.others[title]?.values.joined() ?? $0.here[part]), cloud: cloud == nil ? nil : Self.version($0.cloud[part]), agreed: ($0.allowed[part] ?? nil).map { Digest($0) }) }
    }

    package func exportCloudSave(of title: TitleID, part: SavePart, cloud: SaveCloudPlace, expecting digest: Digest, to folder: URL) async throws(Reason) {
        guard let text = self.cloud[part], digest.rawValue == text else { throw Reason.cloudChanged }
        try Self.write(text, to: folder)
    }

    package func exportLocalSave(of title: TitleID, part: SavePart, to folder: URL) async throws(Reason) {
        if let kept = shelf.withLock({ $0.others[title] }) {
            for (name, text) in kept {
                let save = SaveCopy.save(in: folder).appendingPathComponent(name, isDirectory: true)
                do {
                    try FileManager.default.createDirectory(at: save, withIntermediateDirectories: true)
                    for file in ["PARAM.SFO", Self.file] { try Data(text.utf8).write(to: save.appendingPathComponent(file)) }
                } catch {
                    throw Reason(error)
                }
            }
            return
        }
        guard let text = here[part] else { throw Reason.notFound }
        try Self.write(text, to: folder)
    }

    package func restoreSave(of title: TitleID, part: SavePart, from folder: URL) async throws(Reason) -> SaveVersion {
        guard let text = Self.text(in: SaveCopy.save(in: folder)) else { throw Reason.damagedFile }
        shelf.withLock { $0.here[part] = text }
        return SaveVersion(digest: Digest(text), modified: .distantPast)
    }

    package func sendSave(of title: TitleID, part: SavePart, cloud: SaveCloudPlace, over known: Digest?) async throws(Reason) -> Bool {
        send(here[part], as: part)
    }

    package func sendCopy(_ copy: URL, of title: TitleID, part: SavePart, cloud: SaveCloudPlace) async throws(Reason) -> Bool {
        send(Self.text(in: SaveCopy.save(in: copy)), as: part)
    }

    private func send(_ text: String?, as part: SavePart) -> Bool {
        shelf.withLock { shelf in
            guard let allowed = shelf.allowed[part], allowed == shelf.cloud[part] else { return false }
            shelf.cloud[part] = text
            shelf.allowed[part] = text
            return true
        }
    }

    package func allowSend(of title: TitleID, part: SavePart, over digest: Digest?, damage: Digest?, in cloud: SaveCloudPlace) async throws(Reason) {
        shelf.withLock { $0.allowed[part] = .some(digest?.rawValue) }
    }

    package func digest(ofSave folder: URL) async throws(Reason) -> Digest? { Self.text(in: folder).map { Digest($0) } }
    package func consoleUsers(of plan: SessionPlan) async -> [UserSlot: String] { Self.users }
    package func keptTitles() async -> [TitleID] { shelf.withLock { Array($0.others.keys) } }
    package func lastCommit(of title: TitleID) async throws(Reason) -> Int { shelf.withLock { $0.commit } }
    package func recordCommit(_ number: Int, of title: TitleID) async throws(Reason) { shelf.withLock { $0.commit = max($0.commit, number) } }
    package func eraseSave(of title: TitleID, part: SavePart) async throws(Reason) { shelf.withLock { $0.here[part] = nil } }
    package func layOutSaves(_ copies: SaveCopies, in folder: URL) async throws(Reason) {
        throw .unsupported
    }

    package func findSaves(in source: URL, of title: TitleID?, staging: URL) async throws(Reason) -> [FoundSave] { [] }
    package func holdDeviceSave(of title: TitleID, for person: PersonRef?, first: PersonRef?) async throws(Reason) {
        shelf.withLock { shelf in
            shelf.holder = person
            shelf.parked.append(shelf.here)
        }
    }
    package func holdsDeviceSave(of title: TitleID, for person: PersonRef?, first: PersonRef?) async throws(Reason) -> Bool { shelf.withLock { ($0.holder ?? first) == person } }
    package func separateSaves(of title: TitleID, kinds: Set<SaveKind>) async throws(Reason) -> JointSave? { nil }
    package func separateCopy(_ folder: URL, kinds: Set<SaveKind>, into target: URL) async throws(Reason) -> JointSave? { nil }
    package func separateCloudSave(of title: TitleID, kinds: Set<SaveKind>, from folder: URL, slot: UserSlot, into cloud: SaveCloudPlace) async throws(Reason) -> JointSave? { nil }
    package func claimDeviceSave(of title: TitleID, from folder: URL, into cloud: SaveCloudPlace) async throws(Reason) {}
    package func tryOut(_ folder: URL) async throws(Reason) {}
    package func bringSave(_ digest: Digest, of title: TitleID, part: SavePart, from old: SaveCloudPlace, to new: SaveCloudPlace, over known: Digest?) async throws(Reason) -> Bool { false }
    package func adoptDeviceIdentity(_ identity: String) async throws(Reason) {}
}
