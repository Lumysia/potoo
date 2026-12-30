public enum CapabilityTag: IdentifierTag {}

/// Something an installed game can do on this device. The interface checks capabilities by
/// name and never by engine; a runtime adds one by reporting a new name, and names a reader
/// doesn't know are ignored.
public typealias Capability = Identifier<CapabilityTag>

extension Identifier where Tag == CapabilityTag {
    public static let localWireless: Capability = "local-wireless"
    public static let onlineRooms: Capability = "online-rooms"
    public static let cloudSaves: Capability = "cloud-saves"
    public static let multipleUserSlots: Capability = "multiple-user-slots"
    public static let cheats: Capability = "cheats"
    public static let resourceMods: Capability = "resource-mods"
    public static let codeMods: Capability = "code-mods"
    /// Code a mod brings as whole modules, loaded beside the game's own.
    public static let codePlugins: Capability = "code-plugins"
    /// Modules that take the place of the game's own.
    public static let codeReplacement: Capability = "code-replacement"
    public static let hdr: Capability = "hdr"
    public static let inGameOverlay: Capability = "in-game-overlay"
    public static let screenshots: Capability = "screenshots"
    /// Others can watch the game while it runs.
    public static let sharing: Capability = "sharing"
    /// People on other devices can play along with their own controllers (`EngineCommand.guest`).
    public static let guests: Capability = "guests"
    /// The game reads amiibo, and the engine can put one from a dump file on its reader.
    public static let amiibo: Capability = "amiibo"
}

extension Set where Element == Capability {
    /// Whether every capability an action needs is present, with the reason if not.
    public func availability(of needed: Set<Capability>) -> Availability {
        let missing = needed.subtracting(self)
        guard missing.isEmpty else {
            return .unavailable(Reason.missingCapability.with(["capabilities": missing.sorted().map(\.rawValue).joined(separator: ",")]))
        }
        return .available
    }
}
