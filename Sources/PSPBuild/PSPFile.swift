import Foundation
import PotooBuildHost
import PotooInterface
import PotooPSP

/// What the engine's own reader says a file is.
struct PSPFile: Decodable {
    private enum CodingKeys: String, CodingKey {
        case kind, icon, title = "TITLE", titles, disc = "DISC_ID", category = "CATEGORY", discVersion = "DISC_VERSION", appVersion = "APP_VER"
    }

    private static let homebrew = "MG", patch = "PG"
    private static let icon = "icon.png"

    var kind: String
    var icon: Bool
    var title: String?
    var titles: [String: String]?
    var disc: String?
    var category: String?
    var discVersion: String?
    var appVersion: String?

    static func read(_ file: URL, with reader: URL, art: URL) async throws(Reason) -> PSPFile {
        try FileManager.default.createDirectory(at: art, withIntermediateDirectories: true, reason: "art")
        let said = try await Tool.output(reader.path, [file.path, art.path], environment: PSPConfig.environment)
        guard let read = try? JSONDecoder().decode(PSPFile.self, from: Data(said.utf8)) else { throw Reason.unexpected.with(["tool": "potoo-reader"]) }
        return read
    }

    /// Nil for a file that belongs to no game PPSSPP plays: a video, a PS1 game, the loose
    /// executable of an update or a program without a title.
    var code: String? {
        switch kind {
        case "disc", "update", "addon": realDisc
        case "package": category == Self.patch ? nil : isHomebrew ? title.flatMap(PSPCode.homebrew(titled:)) : realDisc
        default: nil
        }
    }

    var isHomebrew: Bool { kind == "package" && category == Self.homebrew }

    var part: SourceDescription.Kind {
        switch kind {
        case "update": .update
        case "addon": .dlc
        default: .base
        }
    }

    /// Files say anything here, and it goes into names and numbers.
    var version: String { [appVersion, discVersion].compactMap { $0 }.first(where: Self.isVersion).map(Self.plain) ?? "1.00" }

    private var realDisc: String? {
        disc.map { $0.replacing("-", with: "").uppercased() }.flatMap { PSPCode.isDisc($0) ? $0 : nil }
    }

    func description(art: URL) -> SourceDescription? {
        guard let game = code.flatMap(GamePlatform.psp.title) else { return nil }
        return SourceDescription(
            title: game, kind: part, version: Self.number(version),
            covers: icon ? [PSPLanguage.of(disc: realDisc): art.appending(path: Self.icon)] : [:],
            displayVersion: part == .dlc ? nil : version, names: part == .update ? [:] : names
        )
    }

    /// The same for every copy of a disc however it was compressed. Homebrew rarely counts its
    /// versions, so there each file is a build of its own.
    func gameBuild(of file: Digest, updatedBy update: PSPFile?) -> GameBuildID? {
        guard let code else { return nil }
        if isHomebrew { return file.rawValue.split(separator: ":").last.map { GameBuildID(String($0.prefix(32))) } }
        return GameBuildID("\(code)-\((update ?? self).version)")
    }

    private var names: [String: String] {
        var names = Dictionary((titles ?? [:]).compactMap { number, name in PSPLanguage.tag(number).map { ($0, Self.line(name)) } }) { first, _ in first }
        names = names.filter { !$0.value.isEmpty }
        let language = PSPLanguage.of(disc: isHomebrew ? nil : realDisc)
        if names[language] == nil, let title, !Self.line(title).isEmpty { names[language] = Self.line(title) }
        return names
    }

    private static func line(_ name: String) -> String {
        name.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    /// Updates write 1.01 as 01.01.
    private static func plain(_ version: String) -> String {
        let number = number(version)
        return "\(number / 100).\(version.suffix(2))"
    }

    /// 1.05 is 105.
    static func number(_ version: String) -> Int64 {
        guard isVersion(version) else { return 0 }
        let parts = version.split(separator: ".").compactMap { Int64($0) }
        return parts[0] * 100 + parts[1]
    }

    private static func isVersion(_ text: String) -> Bool {
        text.wholeMatch(of: /[0-9]{1,4}\.[0-9]{2}/) != nil
    }
}

enum PSPLanguage {
    private static let tags = ["ja", "en-US", "fr", "es", "de", "it", "nl", "pt-PT", "ru", "ko", "zh-Hant", "zh-Hans"]

    /// The language the console's own settings count as `number`.
    static func tag(_ number: String) -> String? {
        Int(number).flatMap { tags.indices.contains($0) ? tags[$0] : nil }
    }

    /// The language of a game's plain title: a disc id's third letter is where it was sold.
    static func of(disc: String?) -> String {
        switch disc?.dropFirst(2).first {
        case "J": "ja"
        case "K": "ko"
        default: "en-US"
        }
    }
}
