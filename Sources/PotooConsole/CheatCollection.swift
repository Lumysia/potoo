import Foundation
import PotooInterface

/// A public cheat collection in the layout the common console tools read: for each game a
/// `cheats/<title>.json` whose members are builds, each an object of cheat texts, and a
/// `versions/<title>.json` naming the build of each version number. Collections state no
/// licence, so they are only fetched at run time and the repository holds their addresses alone.
struct CheatCollection: Sendable {
    /// Names the collection's folder beside a game's cheats; never changes.
    var id: String
    var source: CheatSource
    var root: URL

    /// The collections every device looks a game up in. Their cheats are listed in this order,
    /// and a cheat two of them carry keeps the first one's name.
    static let all = [
        CheatCollection(
            id: "switch-cheats-db",
            source: CheatSource(name: "switch-cheats-db", page: URL(string: "https://github.com/HamletDuFromage/switch-cheats-db")!),
            root: URL(string: "https://raw.githubusercontent.com/HamletDuFromage/switch-cheats-db/master/")!
        ),
        CheatCollection(
            id: "nx-cheats-db",
            source: CheatSource(name: "nx-cheats-db", page: URL(string: "https://github.com/sthetix/nx-cheats-db")!),
            root: URL(string: "https://raw.githubusercontent.com/sthetix/nx-cheats-db/main/")!
        ),
    ]

    enum Document: String, CaseIterable, Sendable {
        case cheats, versions
    }

    func url(of document: Document, for title: TitleID) -> URL {
        root.appendingPathComponent(document.rawValue, isDirectory: true).appendingPathComponent("\(title.rawValue.uppercased()).json")
    }

    /// Each build's cheats in a game's cheats file, by the engine's name for the build. A build
    /// written both under its whole id and under the engine's name is one build; a member that
    /// names no build (credits, the title's own id) is left out. Nil when the file isn't a
    /// collection's.
    static func builds(in data: Data, of title: TitleID) -> [String: CheatFile]? {
        guard let value = OrderedValue(json: data), case .object(let members) = value else { return nil }
        var builds: [String: [CheatFile]] = [:]
        for member in members {
            guard let name = BuildName.parse(member.key), name != title.rawValue.uppercased() else { continue }
            let text = member.value.members.compactMap { cheat -> String? in
                if case .string(let text) = cheat.value { text } else { nil }
            }.joined(separator: "\n")
            builds[name, default: []].append(CheatFile(text))
        }
        return builds.mapValues(CheatFile.merged)
    }

    /// The version number of each build a game's versions file names, by the engine's name for
    /// the build. Nil when the file isn't a collection's.
    static func versions(in data: Data) -> [String: Int64]? {
        guard let members = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return nil }
        var versions: [String: Int64] = [:]
        for (key, value) in members {
            guard let number = Int64(key), let id = value as? String, let name = BuildName.parse(id) else { continue }
            versions[name] = max(versions[name] ?? number, number)
        }
        return versions
    }
}

/// The engine names a build by the first 16 digits of its build id, in capitals; collections
/// write either that or the whole id.
enum BuildName {
    static func of(_ build: GameBuildID) -> String {
        build.rawValue.prefix(16).uppercased()
    }

    static func parse(_ key: String) -> String? {
        guard (16...64).contains(key.utf8.count), key.utf8.allSatisfy(isHexDigit) else { return nil }
        return key.prefix(16).uppercased()
    }

    private static func isHexDigit(_ byte: UInt8) -> Bool {
        (UInt8(ascii: "0")...UInt8(ascii: "9")).contains(byte) || (UInt8(ascii: "a")...UInt8(ascii: "f")).contains(byte) || (UInt8(ascii: "A")...UInt8(ascii: "F")).contains(byte)
    }
}
