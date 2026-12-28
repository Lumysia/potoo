import Foundation
import PotooInterface

public enum ModOffer: Hashable, Sendable {
    case onDevice(isOn: Bool)
    case offered
    case unavailable
}

extension AppModel {
    public func offer(of entry: WorkshopEntry) async -> ModOffer {
        guard let item = await services.workshop.items(for: entry.games.first).first(where: { $0.entry.id == entry.id }) else { return .unavailable }
        guard item.entry.parts == entry.parts else { return .unavailable }
        guard item.onDevice else { return .offered }
        guard let title = item.entry.games.first, let choice = await services.library.choice(for: title) else { return .onDevice(isOn: false) }
        return .onDevice(isOn: choice.modEntries.contains(entry.id))
    }

    public func get(_ entry: WorkshopEntry) async -> Reason? {
        await attempt {
            try await self.services.workshop.subscribe(entry.id)
            if let title = entry.games.first { try await self.services.turnOnNew([entry.id], for: title) }
        }
    }

    public func asksBeforeGetting(_ entry: WorkshopEntry) -> Bool {
        services.asksBeforeGetting(entry)
    }
}
