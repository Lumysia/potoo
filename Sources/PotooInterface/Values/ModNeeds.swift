/// What a mod says it needs from the game's start, beyond the files it brings. Each engine
/// runtime turns it into its own settings.
public struct ModNeeds: Codable, Hashable, Sendable {
    public var wantsLAN: Bool
    /// Private address ranges (CIDR) of tunnels that count as the local network.
    public var lanTunnels: [String]
    public var keepsRunning: Bool
    public var needsStorageCard: Bool
    /// Paths on the storage card; while one exists, the save on this device is never replaced.
    /// A path ending in `/*` exists while that folder holds anything.
    public var holdsSaveWhile: [String]
    /// The start of the line the mod's code logs once it runs.
    public var startupLine: String?

    public init(wantsLAN: Bool = false, lanTunnels: [String] = [], keepsRunning: Bool = false, needsStorageCard: Bool = false, holdsSaveWhile: [String] = [], startupLine: String? = nil) {
        self.wantsLAN = wantsLAN
        self.lanTunnels = lanTunnels
        self.keepsRunning = keepsRunning
        self.needsStorageCard = needsStorageCard
        self.holdsSaveWhile = holdsSaveWhile
        self.startupLine = startupLine
    }
}
