import Foundation
import GRDB
import PotooInterface

/// The cloud once kept one device save per game for everyone who used it. It belongs to whoever
/// began its history, and everyone else starts without it.
extension SavesModule {
    private enum Beginner {
        case owner
        case someoneElse
    }

    func claimDeviceSave(_ title: TitleID, _ game: GameEngine, _ cloud: any SaveCloud, into place: SaveCloudPlace) async throws(Reason) {
        guard let owner = place.owner(of: .device), try await kinds(of: title, game).contains(.device) else { return }
        try await once("\(title.rawValue)/\(JointPlace.unowned.rawValue)") { module async throws(Reason) in
            guard try await module.isWaiting(title, .unowned), let unowned = try await cloud.unownedDeviceSave(of: title) else { return }
            let owned = try await cloud.lineage(of: title, owner: owner, as: .device)
            switch try await module.beginner(of: unowned.history, owned: owned) {
            case .owner:
                try await game.runtime.claimDeviceSave(of: title, from: unowned.folder, into: place)
                try await module.finishClaim(of: title, with: unowned.history)
            case .someoneElse:
                try await module.setAside(title, takenFrom: SaveLineage(unowned.history), game.runtime)
                try await module.finishClaim(of: title, with: [])
            }
        }
    }

    /// Entries from before devices were named say nothing, so the first one that tells decides. When
    /// none does, another of the owner's devices may have claimed it already.
    private func beginner(of history: [SaveLineageEntry], owned: SaveLineage) async throws(Reason) -> Beginner {
        for entry in history.sorted(by: { ($0.at, $0.id) < ($1.at, $1.id) }) {
            if entry.device == device { return .owner }
            guard let writer = entry.peer else { continue }
            guard slot == .primary, let isOwnPeer else { break }
            return await isOwnPeer(writer) ? .owner : .someoneElse
        }
        let claimed = Set(owned.entries.map(\.id))
        guard history.contains(where: { claimed.contains($0.id) }) else { throw .cloudUnavailable.with(["step": "owner"]) }
        return .owner
    }

    /// Only a copy that nobody played on here goes, and it stays among the backups.
    private func setAside(_ title: TitleID, takenFrom history: SaveLineage, _ runtime: any EngineRuntime) async throws(Reason) {
        let part = SavePart.device
        let played = try await reading(store) { db in try SavesTables.entries(of: title, part: part, in: db) }
        guard played.isEmpty, let local = try await runtime.saveReport(of: title, part: part, cloud: nil).local, let taken = history.version(of: local.digest) else { return }
        try await keep(.replaced, of: title, part: part, digest: local.digest, gameBuild: taken.gameBuild, entry: nil) { target throws(Reason) in
            try await runtime.exportLocalSave(of: title, part: part, to: target)
        }
        try await runtime.eraseSave(of: title, part: part)
        try await writing(store) { db in try SavesTables.clearCurrent(of: title, part: part, in: db) }
        Self.log.note("another person's device save set aside title=\(title.rawValue)")
    }

    private func finishClaim(of title: TitleID, with history: [SaveLineageEntry]) async throws(Reason) {
        let player = player
        try await writing(store) { db in
            for entry in history { try SavesTables.record(entry, kept: true, in: db) }
            try SavesTables.appendAgain(title, part: .device, in: db)
            try SavesTables.setSeparated(title, player, .unowned, in: db)
        }
        await appendWaiting()
    }
}
