import Foundation
import PotooInterface

struct CheatCollection: Sendable {
    /// Names the collection's folder on disk; never changes.
    var id: String
    var source: CheatSource
    var root: URL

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
        root.appendingPathComponent(document.rawValue, isDirectory: true).appendingPathComponent("\(title).json")
    }

    /// A build written both under its whole id and under the engine's name is one build; a member
    /// that names no build is left out.
    static func builds(in data: Data, of title: TitleID) -> [String: CheatFile]? {
        guard let value = OrderedValue(json: data), case .object(let members) = value else { return nil }
        var builds: [String: [CheatFile]] = [:]
        for member in members {
            guard let name = BuildName.parse(member.key), name != title.rawValue else { continue }
            let text = member.value.members.compactMap { cheat -> String? in
                if case .string(let text) = cheat.value { text } else { nil }
            }.joined(separator: "\n")
            builds[name, default: []].append(CheatFile(text))
        }
        return builds.mapValues(CheatFile.merged)
    }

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
