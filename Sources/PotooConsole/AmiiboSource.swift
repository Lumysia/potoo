import Foundation
import PotooInterface

enum AmiiboSource {
    static let base = URL(string: "https://raw.githubusercontent.com/8bitDream/AmiiboAPI/master/")!
    static let figures = "database/amiibo.json"
    static let games = "database/games_info.json"

    static func picture(of figure: String) -> URL {
        base.appendingPathComponent("images/icon_\(figure.prefix(8))-\(figure.suffix(8)).png")
    }

    static func figures(in list: Data) -> [AmiiboFigure] {
        guard let root = try? JSONSerialization.jsonObject(with: list) as? [String: Any], let amiibos = root["amiibos"] as? [String: Any] else { return [] }
        let series = root["amiibo_series"] as? [String: String] ?? [:]
        let franchises = root["game_series"] as? [String: String] ?? [:]
        let kinds = root["types"] as? [String: String] ?? [:]
        var figures = amiibos.compactMap { key, value -> AmiiboFigure? in
            guard let id = plain(key), id.count == 16, let name = (value as? [String: Any])?["name"] as? String else { return nil }
            let line = series.first { plain($0.key) == String(id.dropFirst(12).prefix(2)) }?.value ?? ""
            let franchise = franchises.first { plain($0.key) == String(id.prefix(3)) }?.value ?? ""
            return AmiiboFigure(id: id, name: name, series: line, franchise: franchise, picture: picture(of: id))
        }
        let shared = Dictionary(grouping: figures) { [$0.name, $0.series] }.filter { $0.value.count > 1 }
        for index in figures.indices where shared[[figures[index].name, figures[index].series]] != nil {
            let id = figures[index].id
            let kind = kinds.first { plain($0.key) == String(id.dropFirst(6).prefix(2)) }?.value
            figures[index].edition = [kind, String(id.dropFirst(8).prefix(4)).uppercased()].compactMap { $0 }.joined(separator: " ")
        }
        return figures.sorted { ($0.name, $0.id) < ($1.name, $1.id) }
    }

    static func family(of game: String, in figures: [AmiiboFigure]) -> AmiiboFamily? {
        let franchise = Set(figures.map(\.franchise)).filter { !$0.isEmpty && starts(game, with: $0) }.max { $0.count < $1.count }
        return franchise.map { franchise in AmiiboFamily(franchise: franchise, figures: Set(figures.filter { $0.franchise == franchise }.map(\.id))) }
    }

    private static func starts(_ game: String, with franchise: String) -> Bool {
        guard let start = game.range(of: franchise, options: [.caseInsensitive, .diacriticInsensitive, .anchored]) else { return false }
        return game[start.upperBound...].first.map { !$0.isLetter && !$0.isNumber } ?? true
    }

    struct Uses {
        var figures: [TitleID: Set<String>] = [:]
        var names: [TitleID: String] = [:]

        var games: [AmiiboGame] {
            names.map { AmiiboGame(id: $0.key, name: $0.value) }.sorted { ($0.name, $0.id.rawValue) < ($1.name, $1.id.rawValue) }
        }
    }

    static func uses(in games: Data) -> Uses {
        guard let root = try? JSONSerialization.jsonObject(with: games) as? [String: Any], let amiibos = root["amiibos"] as? [String: Any] else { return Uses() }
        var uses = Uses()
        for (key, value) in amiibos {
            guard let id = plain(key), let entry = value as? [String: Any] else { continue }
            for list in ["gamesSwitch", "gamesSwitch2"] {
                for game in entry[list] as? [[String: Any]] ?? [] {
                    for title in game["gameID"] as? [String] ?? [] {
                        let title = TitleID(title)
                        uses.figures[title, default: []].insert(id)
                        if let name = game["gameName"] as? String, uses.names[title] == nil { uses.names[title] = name }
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
