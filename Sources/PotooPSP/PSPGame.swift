import PotooInterface

extension EngineID {
    public static let ppsspp: EngineID = "ppsspp"
}

/// Where the parts of a PSP game go in its folder.
public enum PSPGame {
    public static let framework = "engine/PPSSPP.framework"
    public static let app = "engine/PPSSPP.app"
    public static let assets = "assets"
    /// Its files go into the game's folder on the memory stick.
    public static let update = "update"
    /// A folder for each add-on, whose files go to the same place.
    public static let addons = "addons"

    /// The game's one file, which keeps its ending.
    public static func file(ending: String) -> String { "game.\(ending)" }

    public static func isFile(_ name: String) -> Bool { name.hasPrefix(file(ending: "")) }
}
