import PotooInterface

extension EngineID {
    public static let ppsspp: EngineID = "ppsspp"
}

/// Where the parts of a PSP game go in its folder.
public enum PSPGame {
    /// Whose releases the engine comes from.
    public static let engineRepository = "potoo-app/psp-engine"
    public static let framework = "engine/PPSSPP.framework"
    public static let app = "engine/PPSSPP.app"
    public static let assets = "assets"
    /// What lay beside the game in its own `.pkg`; its files go into the game's folder on the memory
    /// stick, as those of the update do.
    public static let beside = "beside"
    public static let update = "update"
    /// A folder for each add-on, whose files go to the same place.
    public static let addons = "addons"

    /// The game's one file, which keeps its ending.
    public static func file(ending: String) -> String { "game.\(ending)" }

    public static func isFile(_ name: String) -> Bool { name.hasPrefix(file(ending: "")) }
}
