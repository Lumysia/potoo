import Foundation

/// Where a player's saves meet those of their other devices: one place at a time.
public enum SaveSyncChoice: Hashable, Sendable {
    case iCloud
    /// A folder the player picked, by its name. Whatever keeps it the same on their devices carries the saves.
    case folder(String)
    case thisDevice
}

/// What a player chooses to sync saves with.
public enum SaveSyncTarget: Hashable, Sendable {
    case iCloud
    /// A folder the system just let the player pick.
    case folder(URL)
    case thisDevice
}

public struct SaveSyncState: Hashable, Sendable {
    /// Nil when nothing is chosen and this copy of the app has no iCloud to use on its own; saves then stay on this device.
    public var choice: SaveSyncChoice?
    /// Why saves don't sync with the chosen place right now.
    public var trouble: Reason?
    /// Whether this copy of the app has iCloud storage.
    public var offersICloud: Bool

    public init(choice: SaveSyncChoice?, trouble: Reason? = nil, offersICloud: Bool) {
        self.choice = choice
        self.trouble = trouble
        self.offersICloud = offersICloud
    }
}

/// One player's choice of the place their saves sync with.
public protocol SaveSync: Sendable {
    /// Changes nothing, also when the player never chose.
    func state() async -> SaveSyncState
    /// Copies what the place used until now holds to the new one, where it isn't there yet, and
    /// only then syncs with it. The old place keeps all it has. When it throws, the choice is the
    /// one before, and choosing again goes on where it stopped.
    func choose(_ target: SaveSyncTarget) async throws(Reason)
}
