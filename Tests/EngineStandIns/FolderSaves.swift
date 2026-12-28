import Foundation
import PotooInterface
@testable import PotooNxnative

/// The engine's own save sync builds on Apple's systems only. Elsewhere this keeps the same folders by the same rule: only the cloud save last seen is replaced.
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

    private func seen(_ title: TitleID, _ part: SavePart) -> URL { SaveCopy.piece(".sync", of: live(title, part)) }

    private func there(_ title: TitleID, _ part: SavePart, _ cloud: SaveCloudPlace) throws(Reason) -> URL {
        guard let folder = cloud.folder(of: part), let owner = cloud.owner(of: part) else { throw Reason.cloudUnavailable }
        let name = if case .person(let person) = owner { SaveStems.stem(of: person) } else { SaveCopy.deviceName }
        return folder.appendingPathComponent(title.rawValue, isDirectory: true).appendingPathComponent(name, isDirectory: true)
    }

    private func version(_ save: URL) -> SaveVersion? {
        ShelfOfSaves.text(in: save).map { SaveVersion(digest: Digest($0), modified: .distantPast) }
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
        var taken: SaveVersion?
        if let cloud { taken = version(try there(title, part, cloud)) }
        return SaveReport(local: version(live(title, part)), cloud: taken)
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

    func exportCloud(of title: TitleID, part: SavePart, cloud: SaveCloudPlace, expecting digest: Digest, to target: URL) throws(Reason) {
        let file = try there(title, part, cloud)
        guard version(file)?.digest == digest else { throw Reason.cloudChanged }
        try replace(SaveCopy.save(in: target), with: file)
    }

    func send(of title: TitleID, part: SavePart, cloud: SaveCloudPlace) throws(Reason) -> Bool {
        try send(live(title, part), of: title, part: part, cloud: cloud)
    }

    func send(copy: URL, of title: TitleID, part: SavePart, cloud: SaveCloudPlace) throws(Reason) -> Bool {
        try send(SaveCopy.save(in: copy), of: title, part: part, cloud: cloud)
    }

    private func send(_ save: URL, of title: TitleID, part: SavePart, cloud: SaveCloudPlace) throws(Reason) -> Bool {
        let file = try there(title, part, cloud), here = version(save)?.digest, taken = version(file)?.digest
        let agreed = try? String(contentsOf: seen(title, part), encoding: .utf8)
        guard here != taken else { return true }
        guard here != nil, taken == nil || taken?.rawValue == agreed else { return false }
        try replace(file, with: save)
        try allowSend(of: title, part: part, over: here, in: cloud)
        return true
    }

    func allowSend(of title: TitleID, part: SavePart, over digest: Digest?, in cloud: SaveCloudPlace) throws(Reason) {
        do {
            try FileManager.default.createDirectory(at: places.title(title), withIntermediateDirectories: true)
            try Data((digest?.rawValue ?? "").utf8).write(to: seen(title, part), options: .atomic)
        } catch {
            throw Reason(error)
        }
    }

    func holdsDevice(_ title: TitleID, for person: PersonRef?, first: PersonRef?) throws(Reason) -> Bool { true }
    func holdDevice(_ title: TitleID, for person: PersonRef?, first: PersonRef?) throws(Reason) {}
    func separate(_ title: TitleID, kinds: Set<SaveKind>) throws(Reason) -> JointSave? { nil }
    func separateCopy(_ copy: URL, kinds: Set<SaveKind>, into target: URL) throws(Reason) -> JointSave? { nil }
    func separateCloud(_ title: TitleID, kinds: Set<SaveKind>, from folder: URL, slot: UserSlot, into cloud: SaveCloudPlace) throws(Reason) -> JointSave? { nil }
    func claimDevice(_ title: TitleID, from folder: URL, into cloud: SaveCloudPlace) throws(Reason) {}
}
