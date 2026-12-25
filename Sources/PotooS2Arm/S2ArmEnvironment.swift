import Foundation
import PotooGameApps
import PotooInterface
import PotooNxnative

/// The engine is set up by its environment alone, with the names its own launcher uses.
struct S2ArmEnvironment {
    private static let owned = ["S2A_", "NXGAL_", "DM_"]

    private struct LocalPlayer: Encodable {
        var user: String
        var name: String
        var folder: String
    }

    let home: S2ArmHome
    let game: URL
    let control: Data
    let players: [GamePlayer]
    let playing: GamePlayer

    func values(inheriting parent: [String: String]) throws(Reason) -> [String: String] {
        var values = parent.filter { name, _ in !Self.owned.contains { name.hasPrefix($0) } }.merging([
            "HOME": home.url.path,
            "CFFIXED_USER_HOME": home.url.path,
            "S2A_GAME_DATA": game.path,
            "S2A_RYU_DATA": home.console.path,
            "S2A_DOCS": home.documents.path,
            "S2A_SAVE_FOLDER": home.saves.appendingPathComponent(S2ArmHome.folder(of: playing.id), isDirectory: true).path,
            "S2A_SNAPSHOT_DIR": home.snapshots.path,
            "S2A_PLAYTIME": home.title.appendingPathComponent("playtime.json").path,
            "S2A_INPUT_GUIDE_PREFS": home.title.appendingPathComponent("input-guide.json").path,
            "S2A_CHEATS_DIR": home.cheats.path,
            "S2A_MODS_DIR": home.mods.path,
            "NXGAL_SHADER_CACHE_DIR": home.cache.appendingPathComponent("shaders", isDirectory: true).path,
            "NXGAL_PSO_DEV_DIR": home.cache.appendingPathComponent("pso", isDirectory: true).path,
            "S2A_MACRO_DUMP": home.cache.appendingPathComponent("macros", isDirectory: true).path,
            "S2A_PLAYER_USER": S2ArmHome.user(playing.id),
            "S2A_PLAYER_NAME": playing.name,
            "S2A_SYSTEM_LANGUAGE": language,
            "S2A_AUTOPLAY": "0",
            "S2A_IPHONE_VA": "0",
        ]) { $1 }
        if let name = Self.preferred(ControlTitles.read(control).map { ($0.tag, $0.title) }) { values["S2A_GAME_NAME"] = name }
        if players.count > 1 {
            values["S2A_LOCAL_PLAYERS"] = String(decoding: try Wire.encode(players.map { LocalPlayer(user: S2ArmHome.user($0.id), name: $0.name, folder: S2ArmHome.folder(of: $0.id)) }), as: UTF8.self)
        }
        return values
    }

    private var language: String {
        Self.preferred(ControlLanguages.all.map { ($0.tag, $0.name) }) ?? "AmericanEnglish"
    }

    private static func preferred(_ choices: [(tag: String, value: String)]) -> String? {
        let tag = Bundle.preferredLocalizations(from: choices.map(\.tag), forPreferences: Locale.preferredLanguages).first
        return (choices.first { $0.tag == tag } ?? choices.first)?.value
    }
}
