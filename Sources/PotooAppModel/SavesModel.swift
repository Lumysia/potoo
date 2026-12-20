import Foundation
import Observation
import PotooInterface

/// A game's saves page: where the save syncs and how it stands against this device's copy, the
/// backups kept of it, and putting one of them back.
@Observable
public final class SavesModel {
    public let title: TitleID
    public private(set) var standing: SaveStanding?
    /// The backups of the playing player's save, newest first.
    public private(set) var backups: [SaveSnapshot] = []
    public private(set) var isLoaded = false
    public var failure: Reason?

    private let services: AppServices

    public init(title: TitleID, services: AppServices) {
        self.title = title
        self.services = services
    }

    public var slot: UserSlot { services.player.slot }
    public var thisDevice: DeviceID { services.system.device.device.id }

    /// Where the cloud copy of this game's save is kept, for showing the folder.
    public var folder: URL? { standing?.folder }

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
        let records = await services.sessions.records(of: title)
        let expected = records.first { $0.lastSave?.slot == slot }?.lastSave?.digest
        do throws(Reason) {
            standing = try await services.saves.standing(of: title, slot: slot, expected: expected)
        } catch {
            standing = nil
            failure = error
        }
        backups = await services.saves.snapshots(of: title, slot: slot).sorted { ($0.taken, $0.commit) > ($1.taken, $1.commit) }
        isLoaded = true
    }

    public func restore(_ backup: SaveSnapshot) async {
        failure = await attempt { try await self.services.saves.restore(backup) }
        await reload()
    }
}
