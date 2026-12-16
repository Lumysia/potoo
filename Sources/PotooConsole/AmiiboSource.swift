import Foundation
import PotooInterface

/// The public amiibo database each device fetches: the list of figures, and which games read
/// which figure.
enum AmiiboSource {
    static let base = URL(string: "https://raw.githubusercontent.com/8bitDream/AmiiboAPI/master/")!
    static let figures = "database/amiibo.json"
    static let games = "database/games_info.json"

    static func picture(of figure: String) -> URL {
        base.appendingPathComponent("images/icon_\(figure.prefix(8))-\(figure.suffix(8)).png")
    }

    /// The figures in the database's list, by name. A figure's id ends with the number of its series.
    static func figures(in list: Data) -> [AmiiboFigure] {
        guard let root = try? JSONSerialization.jsonObject(with: list) as? [String: Any], let amiibos = root["amiibos"] as? [String: Any] else { return [] }
        let series = root["amiibo_series"] as? [String: String] ?? [:]
        let figures = amiibos.compactMap { key, value -> AmiiboFigure? in
            guard let id = plain(key), id.count == 16, let name = (value as? [String: Any])?["name"] as? String else { return nil }
            let line = series.first { plain($0.key) == String(id.dropFirst(12).prefix(2)) }?.value ?? ""
            return AmiiboFigure(id: id, name: name, series: line, picture: picture(of: id))
        }
        return figures.sorted { ($0.name, $0.id) < ($1.name, $1.id) }
    }

    /// The figures the console's games read, by game.
    static func uses(in games: Data) -> [TitleID: Set<String>] {
        guard let root = try? JSONSerialization.jsonObject(with: games) as? [String: Any], let amiibos = root["amiibos"] as? [String: Any] else { return [:] }
        var uses: [TitleID: Set<String>] = [:]
        for (key, value) in amiibos {
            guard let id = plain(key), let entry = value as? [String: Any] else { continue }
            for list in ["gamesSwitch", "gamesSwitch2"] {
                for game in entry[list] as? [[String: Any]] ?? [] {
                    for title in game["gameID"] as? [String] ?? [] {
                        uses[TitleID(title.uppercased()), default: []].insert(id)
                    }
                }
            }
        }
        return uses
    }

    private static func plain(_ key: String) -> String? {
        let lower = key.lowercased()
        return lower.hasPrefix("0x") ? String(lower.dropFirst(2)) : nil
    }
}
