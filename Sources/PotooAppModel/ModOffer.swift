import Foundation
import PotooInterface

/// What a mod someone sent in a chat is to this device.
public enum ModOffer: Hashable, Sendable {
    /// Its files are here; the game's Mods page switches it.
    case onDevice
    /// It can be fetched.
    case offered
    /// A newer copy of the mod replaced this one, or the player isn't online.
    case unavailable
}

extension AppModel {
    public func offer(of entry: WorkshopEntry) async -> ModOffer {
        guard let item = await services.workshop.items(for: entry.games.first).first(where: { $0.entry.id == entry.id }) else { return .unavailable }
        if item.onDevice { return item.entry.parts == entry.parts ? .onDevice : .unavailable }
        return item.entry.parts == entry.parts ? .offered : .unavailable
    }

    /// Fetches a mod sent in a chat onto this device; returns why it couldn't.
    public func get(_ entry: WorkshopEntry) async -> Reason? {
        await attempt { try await self.services.workshop.subscribe(entry.id) }
    }
}
