import PotooInterface

extension EngineID {
    public static let ppsspp: EngineID = "ppsspp"
}

/// Where the parts of a PSP game go in its folder.
public enum PSPGame {
    public static let framework = "engine/PPSSPP.framework"
    public static let app = "engine/PPSSPP.app"
    public static let assets = "assets"

    /// The game's one file, which keeps its ending.
    public static func file(ending: String) -> String { "game.\(ending)" }

    public static func isFile(_ name: String) -> Bool { name.hasPrefix(file(ending: "")) }
}
