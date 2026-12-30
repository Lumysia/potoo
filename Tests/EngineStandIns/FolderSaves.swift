import Foundation
import PotooInterface
@testable import PotooKeeping
@testable import PotooNxnative

/// The engine's own save sync builds on Apple's systems only. Elsewhere this keeps the same folders by the same rule: only the cloud save last seen is replaced, or the damaged file the player gave up, and a save in the cloud is one file, replaced in one step.
struct FolderSaves: SaveCalls {
    let places: EngineFolders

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

    private func version(_ text: String?) -> SaveVersion? {
        text.map { SaveVersion(digest: Digest($0), modified: .distantPast) }
    }

    private func sent(_ file: URL) -> String? { try? String(contentsOf: file, encoding: .utf8) }

    private func damage(_ file: URL) -> Digest? {
        sent(file) == nil ? (try? Data(contentsOf: file)).map { Digest($0.base64EncodedString()) } : nil
    }

    private func replaceable(_ title: TitleID, _ part: SavePart) -> URL { SaveCopy.piece(".damage", of: live(title, part)) }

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
        var taken: SaveVersion?, broken: Digest?
        if let cloud {
            let file = try there(title, part, cloud)
            taken = version(sent(file))
            broken = damage(file)
        }
        let agreed = try? String(contentsOf: seen(title, part), encoding: .utf8)
        return SaveReport(local: version(ShelfOfSaves.text(in: live(title, part))), cloud: taken, agreed: agreed.map { Digest($0) }, cloudDamage: broken)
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
        guard let text = sent(try there(title, part, cloud)), Digest(text) == digest else { throw Reason.cloudChanged }
        try ShelfOfSaves.write(text, to: target)
    }

    func send(of title: TitleID, part: SavePart, cloud: SaveCloudPlace, over known: Digest?) throws(Reason) -> Bool {
        if known != nil { try allowSend(of: title, part: part, over: known, damage: nil, in: cloud) }
        return try send(live(title, part), of: title, part: part, cloud: cloud)
    }

    func send(copy: URL, of title: TitleID, part: SavePart, cloud: SaveCloudPlace) throws(Reason) -> Bool {
        try send(SaveCopy.save(in: copy), of: title, part: part, cloud: cloud)
    }

    private func send(_ save: URL, of title: TitleID, part: SavePart, cloud: SaveCloudPlace) throws(Reason) -> Bool {
        let file = try there(title, part, cloud), here = ShelfOfSaves.text(in: save), taken = sent(file)
        let agreed = try? String(contentsOf: seen(title, part), encoding: .utf8)
        guard here != taken else { return true }
        guard let here, taken == nil || taken == agreed else { return false }
        if let broken = damage(file) { guard broken.rawValue == (try? String(contentsOf: replaceable(title, part), encoding: .utf8)) else { return false } }
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(here.utf8).write(to: file, options: .atomic)
        } catch {
            throw Reason(error)
        }
        try allowSend(of: title, part: part, over: Digest(here), damage: nil, in: cloud)
        return true
    }

    func allowSend(of title: TitleID, part: SavePart, over digest: Digest?, damage: Digest?, in cloud: SaveCloudPlace) throws(Reason) {
        do {
            try FileManager.default.createDirectory(at: places.title(title), withIntermediateDirectories: true)
            try Data((digest?.rawValue ?? "").utf8).write(to: seen(title, part), options: .atomic)
            try Data((damage?.rawValue ?? "").utf8).write(to: replaceable(title, part), options: .atomic)
        } catch {
            throw Reason(error)
        }
    }

    func holdsDevice(_ title: TitleID, for person: PersonRef?, first: PersonRef?) throws(Reason) -> Bool { true }
    func holdDevice(_ title: TitleID, for person: PersonRef?, first: PersonRef?) throws(Reason) {}
    func separate(_ title: TitleID, kinds: Set<SaveKind>) throws(Reason) -> JointSave? { nil }
    func separateCopy(_ copy: URL, kinds: Set<SaveKind>, into target: URL) throws(Reason) -> JointSave? { nil }
    func separateCloud(_ title: TitleID, kinds: Set<SaveKind>, from folder: URL, slot: UserSlot, into cloud: SaveCloudPlace) throws(Reason) -> JointSave? { nil }
    func tryOut(_ folder: URL) throws(Reason) {}

    func claimDevice(_ title: TitleID, from folder: URL, into cloud: SaveCloudPlace) throws(Reason) {}
    func bring(_ digest: Digest, of title: TitleID, part: SavePart, from old: SaveCloudPlace, to new: SaveCloudPlace, over known: Digest?) throws(Reason) -> Bool { throw Reason.unsupported }
}
