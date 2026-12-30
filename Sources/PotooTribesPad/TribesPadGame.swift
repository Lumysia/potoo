import PotooInterface

extension Identifier where Tag == EngineTag {
    public static let tribesPad: EngineID = "tribespad"
}

/// The one game TribesPad plays here, and where its parts lie in an installed build.
public enum TribesPadGame {
    public static let title: TitleID = "PC-TRIBES-2"
    public static let name = "Tribes 2"
    public static let app = "TribesPad.app"
    /// What the game starts a new player's prefs with, in the app.
    static let prefs = "Contents/Resources/GameData/Profile/base/prefs"
}
