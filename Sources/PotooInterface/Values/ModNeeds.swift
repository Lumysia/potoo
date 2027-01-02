/// What a mod says it needs from the game's start, beyond the files it brings. Each engine
/// runtime turns it into its own settings.
public struct ModNeeds: Codable, Hashable, Sendable {
    public var keepsRunning: Bool
    public var needsStorageCard: Bool
    /// Paths on the storage card; while one exists, the save on this device is never replaced.
    /// A path ending in `/*` exists while that folder holds anything.
    public var holdsSaveWhile: [String]

    public init(keepsRunning: Bool = false, needsStorageCard: Bool = false, holdsSaveWhile: [String] = []) {
        self.keepsRunning = keepsRunning
        self.needsStorageCard = needsStorageCard
        self.holdsSaveWhile = holdsSaveWhile
    }
}
