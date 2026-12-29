import Foundation
import Observation
import PotooInterface

@Observable
public final class SavesModel {
    public struct Save: Identifiable, Sendable {
        public let part: SavePart
        public fileprivate(set) var standing: SaveStanding?
        public fileprivate(set) var backups: [SaveSnapshot] = []
        public fileprivate(set) var isLoading = true

        public var id: SavePart { part }
    }

    public let title: TitleID
    public private(set) var saves: [Save]
    public var failure: Reason?

    private let services: AppServices

    public init(title: TitleID, services: AppServices) {
        self.title = title
        self.services = services
        saves = [Save(part: .player(services.slot))]
    }

    public var slot: UserSlot { services.slot }
    public var thisDevice: DeviceRef { services.system.device.device.id }

    public func holder(of save: SaveLineageEntry?) -> LaunchPrompts.Holder {
        LaunchPrompts.Holder(of: save, services: services)
    }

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
        let parts = await services.saves.parts(of: title, for: slot)
        guard !Task.isCancelled else { return }
        saves = parts.map { part in saves.first { $0.part == part } ?? Save(part: part) }
        let records: [PlayRecord]
        do throws(Reason) {
            records = try await services.sessions.records(of: title)
        } catch {
            guard !Task.isCancelled else { return }
            failure = error
            for index in saves.indices { saves[index].isLoading = false }
            return
        }
        for part in parts {
            var standing: SaveStanding?
            do throws(Reason) {
                standing = try await services.saves.standing(of: title, part: part, expected: records.newestSave(part.kind, ofGameKeeping: Set(parts.map(\.kind))))
            } catch {
                guard !Task.isCancelled else { return }
                failure = error
            }
            var backups: [SaveSnapshot] = []
            do throws(Reason) {
                backups = try await services.saves.snapshots(of: title, part: part).sorted { ($0.taken, $0.commit) > ($1.taken, $1.commit) }
            } catch {
                guard !Task.isCancelled else { return }
                failure = error
            }
            guard !Task.isCancelled else { return }
            guard let index = saves.firstIndex(where: { $0.part == part }) else { continue }
            saves[index] = Save(part: part, standing: standing, backups: backups, isLoading: false)
        }
    }

    public func restore(_ backup: SaveSnapshot) async {
        failure = await attempt { try await self.services.saves.restore(backup) }
        await reload()
    }

    public func delete(_ backup: SaveSnapshot) async {
        failure = await attempt { try await self.services.saves.deleteSnapshot(backup) }
        await reload()
    }
}
