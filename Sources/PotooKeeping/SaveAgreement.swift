import Foundation
import PotooInterface

/// Settles with the cloud which save a session starts from, and what may replace the cloud's later.
package struct SaveAgreement: Sendable {
    private let plan: SessionPlan
    private let kinds: Set<SaveKind>
    private let folder: SessionFolder
    private let saves: any PlacedSaves

    package init(_ plan: SessionPlan, kinds: Set<SaveKind>, folder: SessionFolder, saves: any PlacedSaves) {
        self.plan = plan
        self.kinds = kinds
        self.folder = folder
        self.saves = saves
    }

    /// Leaves in the folder a copy of each save that the cloud doesn't have yet.
    package func reach() async throws(Reason) -> SessionSends? {
        guard let cloud = plan.saves.cloud else { return nil }
        let parts = SavePart.played(in: plan, kinds: kinds).filter { cloud.owner(of: $0) != nil && plan.saves.starts[$0]?.choice != .offline }
        for part in parts {
            try await settle(part, cloud)
        }
        return SessionSends(cloud: cloud, parts: Set(parts), history: plan.saves.history)
    }

    private var title: TitleID { plan.build.title }

    private func settle(_ part: SavePart, _ cloud: SaveCloudPlace) async throws(Reason) {
        let report = try await saves.saveReport(of: title, part: part, cloud: cloud)
        let there = report.cloud?.digest
        var here = report.local?.digest
        if let start = plan.saves.starts[part] {
            guard there == start.against, report.cloudDamage == start.cloudDamage else { throw Reason.cloudChanged }
            if start.choice == .cloud, let there, here != there {
                try await take(part, there, from: cloud)
                here = there
            }
            try await saves.allowSend(of: title, part: part, over: there, damage: start.cloudDamage, in: cloud)
        } else if let there, here == nil || here == there {
            if here == nil { try await take(part, there, from: cloud) }
            here = there
            try await saves.allowSend(of: title, part: part, over: there, damage: nil, in: cloud)
        }
        if here != nil, here != there { try await saves.exportLocalSave(of: title, part: part, to: folder.start(of: part)) }
    }

    private func take(_ part: SavePart, _ digest: Digest, from cloud: SaveCloudPlace) async throws(Reason) {
        let copy = folder.url.appendingPathComponent("cloud-\(part.rawValue)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: copy) }
        try await saves.exportCloudSave(of: title, part: part, cloud: cloud, expecting: digest, to: copy)
        _ = try await saves.restoreSave(of: title, part: part, from: copy)
    }
}

extension SavePart {
    package static func played(in plan: SessionPlan, kinds: Set<SaveKind>) -> [SavePart] {
        let slots = kinds.contains(.player) ? Set(plan.users.keys).union([plan.userSlot]).sorted() : []
        return slots.map(SavePart.player) + (kinds.contains(.device) ? [.device] : [])
    }
}

extension SessionFolder {
    /// A save as the session found it, when the cloud doesn't have it yet.
    func start(of part: SavePart) -> URL { url.appendingPathComponent("start-\(part.rawValue)", isDirectory: true) }
}
