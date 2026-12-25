import Foundation
import PotooInterface

enum JointPlace: String, Sendable {
    case here
    case cloud
    case unowned
}

struct SaveSeparation: Sendable {
    var kinds: Set<SaveKind>
    var held: [JointSave]

    var carried: [SaveKind] {
        guard kinds.count > 1 else { return Array(kinds) }
        let found = Set(held.flatMap(\.parts.keys))
        return found.isEmpty ? [.player] : SaveKind.allCases.filter(found.contains)
    }

    func entries(_ old: [SaveLineageEntry], of slot: UserSlot) -> [SaveLineageEntry] {
        let history = SaveLineage(old)
        return carried.flatMap { kind in
            old.map { carry($0, to: kind, of: slot) } + split(history, kind, of: slot)
        }
    }

    func id(_ entry: String, _ kind: SaveKind) -> String {
        kinds.count > 1 && kind == .device ? "\(entry)/device" : entry
    }

    func splitID(_ joint: JointSave, _ kind: SaveKind) -> String? {
        joint.parts[kind].flatMap { $0.digest == joint.digest ? nil : "separated/\(joint.digest.rawValue)/\(kind.rawValue)" }
    }

    private func carry(_ entry: SaveLineageEntry, to kind: SaveKind, of slot: UserSlot) -> SaveLineageEntry {
        var carried = entry
        carried.id = id(entry.id, kind)
        carried.parents = entry.parents.map { id($0, kind) }
        carried.source = entry.source.map { id($0, kind) }
        carried.part = SavePart(kind, of: slot)
        return carried
    }

    private func split(_ history: SaveLineage, _ kind: SaveKind, of slot: UserSlot) -> [SaveLineageEntry] {
        var entries: [SaveLineageEntry] = []
        for joint in held {
            guard let version = joint.parts[kind], let id = splitID(joint, kind), let known = history.version(of: joint.digest), !entries.contains(where: { $0.id == id }) else { continue }
            var entry = carry(known, to: kind, of: slot)
            entry.id = id
            entry.digest = version.digest
            entry.parents = [self.id(known.id, kind)]
            entry.source = nil
            entry.origin = .converted
            entries.append(entry)
        }
        return entries + joined(history, kind, of: slot)
    }

    private func joined(_ history: SaveLineage, _ kind: SaveKind, of slot: UserSlot) -> [SaveLineageEntry] {
        held.flatMap { newer in
            held.compactMap { older -> SaveLineageEntry? in
                guard newer.digest != older.digest, let newerID = splitID(newer, kind), let olderID = splitID(older, kind), let version = newer.parts[kind],
                      let known = history.version(of: newer.digest), history.isOnPath(older.digest, to: known), history.version(of: older.digest) != nil else { return nil }
                var entry = carry(known, to: kind, of: slot)
                entry.id = "separated/\(older.digest.rawValue)/\(newer.digest.rawValue)/\(kind.rawValue)"
                entry.digest = version.digest
                entry.parents = [olderID, newerID]
                entry.source = newerID
                entry.origin = .chosen
                return entry
            }
        }
    }
}
