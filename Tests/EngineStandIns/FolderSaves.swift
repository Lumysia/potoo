import Foundation
import PotooInterface
@testable import PotooNxnative

/// The engine's own save sync builds on Apple's systems only. Elsewhere this keeps the same folders, without a cloud.
struct FolderSaves: SaveCalls {
    let places: NxnativePlaces

    private func live(_ title: TitleID, _ part: SavePart) -> URL {
        let suffix = switch part {
        case .device: "_device"
        case .player(.primary): ""
        case .player(let slot): "_user\(slot.rawValue)"
        }
        return places.title(title).appendingPathComponent(SaveCopy.name + suffix, isDirectory: true)
    }

    private func replace(_ target: URL, with source: URL) throws(Reason) {
        do {
            try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            if FileManager.default.fileExists(atPath: target.path) { try FileManager.default.removeItem(at: target) }
            try FileManager.default.copyItem(at: source, to: target)
        } catch {
            throw Reason(error)
        }
    }

    func hash(of save: URL) throws(Reason) -> String? { ShelfOfSaves.text(in: save) }

    func report(of title: TitleID, part: SavePart, cloud: SaveCloudPlace?) throws(Reason) -> SaveReport {
        SaveReport(local: try hash(of: live(title, part)).map { SaveVersion(digest: Digest($0), modified: .distantPast) }, cloud: nil)
    }

    func exportLocal(of title: TitleID, part: SavePart, to target: URL) throws(Reason) {
        try replace(SaveCopy.save(in: target), with: live(title, part))
    }

    func restore(of title: TitleID, part: SavePart, from source: URL) throws(Reason) -> SaveVersion {
        try replace(live(title, part), with: SaveCopy.save(in: source))
        guard let restored = try report(of: title, part: part, cloud: nil).local else { throw Reason.damagedFile }
        return restored
    }

    func erase(_ title: TitleID, part: SavePart) throws(Reason) {
        try? FileManager.default.removeItem(at: live(title, part))
    }

    func exportCloud(of title: TitleID, part: SavePart, cloud: SaveCloudPlace, expecting digest: Digest, to target: URL) throws(Reason) { throw Reason.cloudUnavailable }
    func send(of title: TitleID, part: SavePart, cloud: SaveCloudPlace) throws(Reason) -> Bool { false }
    func allowSend(of title: TitleID, part: SavePart, over digest: Digest?, in cloud: SaveCloudPlace) throws(Reason) {}
    func holdsDevice(_ title: TitleID, for person: PersonRef?, first: PersonRef?) throws(Reason) -> Bool { true }
    func holdDevice(_ title: TitleID, for person: PersonRef?, first: PersonRef?) throws(Reason) {}
    func separate(_ title: TitleID, kinds: Set<SaveKind>) throws(Reason) -> JointSave? { nil }
    func separateCopy(_ copy: URL, kinds: Set<SaveKind>, into target: URL) throws(Reason) -> JointSave? { nil }
    func separateCloud(_ title: TitleID, kinds: Set<SaveKind>, from folder: URL, slot: UserSlot, into cloud: SaveCloudPlace) throws(Reason) -> JointSave? { nil }
    func claimDevice(_ title: TitleID, from folder: URL, into cloud: SaveCloudPlace) throws(Reason) {}
}
