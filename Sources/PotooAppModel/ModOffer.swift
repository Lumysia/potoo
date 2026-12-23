import Foundation
import PotooInterface

public enum ModOffer: Hashable, Sendable {
    case onDevice
    case offered
    case unavailable
}

extension AppModel {
    public func offer(of entry: WorkshopEntry) async -> ModOffer {
        guard let item = await services.workshop.items(for: entry.games.first).first(where: { $0.entry.id == entry.id }) else { return .unavailable }
        if item.onDevice { return item.entry.parts == entry.parts ? .onDevice : .unavailable }
        return item.entry.parts == entry.parts ? .offered : .unavailable
    }

    public func get(_ entry: WorkshopEntry) async -> Reason? {
        await attempt { try await self.services.workshop.subscribe(entry.id) }
    }
}
