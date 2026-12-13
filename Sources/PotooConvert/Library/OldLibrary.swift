import Foundation

struct OldArtworkChoice: Hashable, Sendable {
    var kind: String
    var file: String?
    var focusX: Double
    var focusY: Double
}

struct OldLibraryGame: Hashable, Sendable {
    var id: String
    var titleID: String
    var name: String
    var customName: String
    var appPaths: [String]
    var inputs: [String: [String]]
    var hero: OldArtworkChoice?
    var thumbnail: OldArtworkChoice?
    var launchOptions: [String: String]
    var mods: [String]
    var lastPlayed: Date?
}

struct OldLibrary: Sendable {
    var games: [OldLibraryGame]
    var folders: [String]

    static let empty = OldLibrary(games: [], folders: [])

    static func read(_ url: URL) -> OldLibrary? {
        guard let data = Files.data(url), let file = try? JSONDecoder().decode(File.self, from: data) else { return nil }
        let folders = file.folders ?? file.folder.map { [$0] } ?? []
        return OldLibrary(games: file.games.map(\.game), folders: folders.filter { !$0.isEmpty })
    }

    func game(_ title: String) -> OldLibraryGame? { games.first { $0.titleID.uppercased() == title } }

    private struct File: Decodable {
        var games: [Entry]
        var folder: String?
        var folders: [String]?

        init(from decoder: any Decoder) throws {
            if let list = try? [Entry](from: decoder) {
                games = list
                return
            }
            let container = try decoder.container(keyedBy: CodingKeys.self)
            games = try container.decode([Entry].self, forKey: .games)
            folder = try container.decodeIfPresent(String.self, forKey: .folder)
            folders = try container.decodeIfPresent([String].self, forKey: .folders)
        }

        private enum CodingKeys: String, CodingKey { case games, folder, folders }
    }

    private struct Entry: Decodable {
        var game: OldLibraryGame

        private enum CodingKeys: String, CodingKey {
            case id, titleID, name, customName, appPath, macBuilds, inputs, artwork, launchOptions, mods, lastPlayed
        }

        private struct Build: Decodable { var appPath: String? }

        private struct Choice: Decodable {
            struct Source: Decodable { var kind: String; var file: String? }
            struct Focus: Decodable { var x: Double?; var y: Double? }
            var source: Source
            var focus: Focus?
        }

        private struct Artwork: Decodable {
            var hero: Choice?
            var thumbnail: Choice?

            init(from decoder: any Decoder) throws {
                let container = try decoder.container(keyedBy: CodingKeys.self)
                hero = try? container.decodeIfPresent(Choice.self, forKey: .hero)
                thumbnail = try? container.decodeIfPresent(Choice.self, forKey: .thumbnail)
            }

            private enum CodingKeys: String, CodingKey { case hero, thumbnail }
        }

        init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            let builds = (try? container.decodeIfPresent([String: Build].self, forKey: .macBuilds)) ?? [:]
            let appPath = try container.decodeIfPresent(String.self, forKey: .appPath) ?? ""
            let artwork = (try? container.decodeIfPresent(Artwork.self, forKey: .artwork)) ?? nil
            func choice(_ value: Choice?) -> OldArtworkChoice? {
                value.map { OldArtworkChoice(kind: $0.source.kind, file: $0.source.file, focusX: $0.focus?.x ?? 0.5, focusY: $0.focus?.y ?? 0.5) }
            }
            game = OldLibraryGame(
                id: try container.decode(String.self, forKey: .id),
                titleID: try container.decode(String.self, forKey: .titleID).uppercased(),
                name: try container.decode(String.self, forKey: .name),
                customName: try container.decodeIfPresent(String.self, forKey: .customName) ?? "",
                appPaths: ([appPath] + builds.keys.sorted().compactMap { builds[$0]?.appPath }).filter { !$0.isEmpty },
                inputs: (try? container.decodeIfPresent([String: [String]].self, forKey: .inputs)) ?? [:],
                hero: choice(artwork?.hero),
                thumbnail: choice(artwork?.thumbnail),
                launchOptions: (try? container.decodeIfPresent([String: String].self, forKey: .launchOptions)) ?? [:],
                mods: (try? container.decodeIfPresent([String].self, forKey: .mods)) ?? [],
                lastPlayed: try? container.decodeIfPresent(Date.self, forKey: .lastPlayed)
            )
        }
    }
}
