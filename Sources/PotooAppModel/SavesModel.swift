import Foundation
import Observation
import PotooInterface

/// A game's saves page: where the save syncs and how it stands against this device's copy, the
/// backups kept of it, and putting one of them back. A game that keeps a save for the player and
/// one for the device shows both.
@Observable
public final class SavesModel {
    /// One of the saves the game keeps for the playing player: their own, or the device's.
    public struct Save: Identifiable, Sendable {
        public let part: SavePart
        public let standing: SaveStanding?
        /// Newest first.
        public let backups: [SaveSnapshot]

        public var id: SavePart { part }
    }

    public let title: TitleID
    public private(set) var saves: [Save] = []
    public private(set) var isLoaded = false
    public var failure: Reason?

    private let services: AppServices

    public init(title: TitleID, services: AppServices) {
        self.title = title
        self.services = services
    }

    public var slot: UserSlot { services.player.slot }
    public var thisDevice: DeviceID { services.system.device.device.id }

    public func follow() async {
        let changes = services.saves.changes()
        await reload()
        for await change in changes {
            switch change {
            case .committed(let changed, _), .changed(let changed): if changed == title { await reload() }
            }
        }
    }

    public func reload() async {
        let records: [PlayRecord]
        do throws(Reason) {
            records = try await services.sessions.records(of: title)
        } catch {
            failure = error
            isLoaded = true
            return
        }
        let parts = await services.saves.parts(of: title, for: slot)
        var shown: [Save] = []
        for part in parts {
            var standing: SaveStanding?
            do throws(Reason) {
                standing = try await services.saves.standing(of: title, part: part, expected: records.newestSave(part.kind, ofGameKeeping: Set(parts.map(\.kind))))
            } catch {
                failure = error
            }
            var backups: [SaveSnapshot] = []
            do throws(Reason) {
                backups = try await services.saves.snapshots(of: title, part: part).sorted { ($0.taken, $0.commit) > ($1.taken, $1.commit) }
            } catch {
                failure = error
            }
            shown.append(Save(part: part, standing: standing, backups: backups))
        }
        saves = shown
        isLoaded = true
    }

    public func restore(_ backup: SaveSnapshot) async {
        failure = await attempt { try await self.services.saves.restore(backup) }
        await reload()
    }
}
