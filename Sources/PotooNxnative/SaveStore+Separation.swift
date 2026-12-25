#if canImport(Darwin)
import Darwin
import Foundation
import NxnativeSaveSync
import PotooInterface

/// `save` then held the first player's, with the device's in `save_device`; a game that keeps only
/// a device save had it in `save`. The cloud had both in one file.
extension SaveStore {
    private static let jointBundle = "save.dmsync"

    func separate(_ title: TitleID, kinds: Set<SaveKind>) throws(Reason) -> JointSave? {
        try locked(title, .player(.primary)) { joint throws(Reason) in
            guard let pieces = try settled(joint), let folder = pieces[""], let held = try version(of: folder) else { return nil }
            if kinds == [.device] {
                let device = try self.folder(of: title, part: .device)
                if !DeviceSaveHolder(live: device).isNoted { try place(pieces, at: device) }
                return JointSave(digest: held.digest, parts: [.device: held])
            }
            var parts: [SaveKind: SaveVersion] = [.player: held]
            guard kinds.contains(.device) else { return JointSave(digest: held.digest, parts: parts) }
            parts[.device] = try version(of: try self.folder(of: title, part: .device))
            return JointSave(digest: folder == joint ? try jointVersion(of: joint)?.digest ?? held.digest : held.digest, parts: parts)
        }
    }

    func separateCopy(_ copy: URL, kinds: Set<SaveKind>, into target: URL) throws(Reason) -> JointSave? {
        guard let joint = try jointVersion(of: SaveCopy.save(in: copy)) else { return nil }
        var parts: [SaveKind: SaveVersion] = [:]
        for kind in kinds {
            let name = kind == .device && kinds.count > 1 ? SaveCopy.deviceName : SaveCopy.name
            guard let version = try version(of: copy.appendingPathComponent(name, isDirectory: true)) else { continue }
            try SaveCopy.clone(copy, name: name, into: target.appendingPathComponent(kind.rawValue, isDirectory: true))
            parts[kind] = version
        }
        return parts.isEmpty ? nil : JointSave(digest: joint.digest, parts: parts)
    }

    func separateCloud(_ title: TitleID, kinds: Set<SaveKind>, from folder: URL, slot: UserSlot, into cloud: SaveCloudPlace) throws(Reason) -> JointSave? {
        let work = places.caches.appendingPathComponent("separating-\(UUID().uuidString)", isDirectory: true)
        try create(work)
        defer { try? FileManager.default.removeItem(at: work) }
        let bundle = work.appendingPathComponent(Self.jointBundle)
        switch front_save_sync_fetch(folder.appendingPathComponent(Self.jointBundle).path, bundle.path, nil) {
        case 1: break
        case 0: return nil
        default: throw Reason.cloudUnavailable
        }
        var meta = ss_meta()
        let unpacked = work.appendingPathComponent("unpacked", isDirectory: true)
        switch ss_read(bundle.path, unpacked.path, &meta) {
        case Int32(SS_READ_OK): break
        case Int32(SS_READ_MALFORMED): return nil
        default: throw Reason.cloudUnavailable
        }
        let separated = work.appendingPathComponent("separated", isDirectory: true)
        guard let joint = try separateCopy(unpacked, kinds: kinds, into: separated) else { return nil }
        for (kind, version) in joint.parts {
            let part = SavePart(kind, of: slot)
            guard cloud.owner(of: part) != nil else { continue }
            var packed = bundle
            if version.digest != joint.digest {
                packed = work.appendingPathComponent("\(kind.rawValue).dmsync")
                let save = SaveCopy.save(in: separated.appendingPathComponent(kind.rawValue, isDirectory: true))
                guard ss_pack(save.path, title.rawValue, packed.path, &meta) == 0 else { throw Reason(POSIXError(.init(rawValue: errno) ?? .EIO)) }
            }
            var nothing = ss_cloud_id()
            let target = try cloudFile(of: title, part: part, in: cloud)
            guard front_save_sync_store(packed.path, target.path, &nothing) != Int32(SS_STORE_ERR) else { throw Reason.cloudUnavailable }
        }
        return joint
    }

    func claimDevice(_ title: TitleID, from folder: URL, into cloud: SaveCloudPlace) throws(Reason) {
        let work = places.caches.appendingPathComponent("claiming-\(UUID().uuidString)", isDirectory: true)
        try create(work)
        defer { try? FileManager.default.removeItem(at: work) }
        let bundle = work.appendingPathComponent(Self.deviceBundle)
        switch front_save_sync_fetch(folder.appendingPathComponent(Self.deviceBundle).path, bundle.path, nil) {
        case 1: break
        case 0: return
        default: throw Reason.cloudUnavailable
        }
        var nothing = ss_cloud_id()
        let target = try cloudFile(of: title, part: .device, in: cloud)
        guard front_save_sync_store(bundle.path, target.path, &nothing) != Int32(SS_STORE_ERR) else { throw Reason.cloudUnavailable }
    }

    private func settled(_ live: URL) throws(Reason) -> [String: URL]? {
        if let pull = UnfinishedPull.read(beside: live) { return try pull.original(of: live) }
        var save = live
        if let pending = PendingSave.read(beside: live) {
            guard let start = try startCopy(pending, of: live) else { return nil }
            save = SaveCopy.save(in: start)
        }
        return Dictionary(uniqueKeysWithValues: SaveCopy.pieces.map { ($0, SaveCopy.piece($0, of: save)) })
    }

    /// The folder comes last, so a copy cut short is made again.
    private func place(_ pieces: [String: URL], at target: URL) throws(Reason) {
        guard try !SaveCopy.holdsFiles(target) else { return }
        let manager = FileManager.default
        do {
            for suffix in SaveCopy.pieces.reversed() {
                let final = SaveCopy.piece(suffix, of: target), staging = URL(fileURLWithPath: target.path + ".separating")
                try? manager.removeItem(at: staging)
                if manager.fileExists(atPath: final.path) { try manager.removeItem(at: final) }
                guard let source = pieces[suffix], manager.fileExists(atPath: source.path) else { continue }
                try manager.copyItem(at: source, to: staging)
                try manager.moveItem(at: staging, to: final)
            }
        } catch {
            throw Reason(error)
        }
    }

    private func jointVersion(of save: URL) throws(Reason) -> SaveVersion? {
        var meta = ss_meta()
        guard ss_scan(save.path, &meta) == 0 else { throw Reason.damagedFile.with(["save": "joint"]) }
        guard meta.files > 0 else { return nil }
        return SaveVersion(digest: Self.digest(meta), modified: Date(timeIntervalSince1970: TimeInterval(meta.saved)))
    }
}
#endif
