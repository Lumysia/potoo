import Foundation

public enum ArtKind: String, CaseIterable, Codable, Sendable {
    /// The art of a game's tile, for a game whose files carry no icon.
    case cover
    /// Wide key art.
    case banner
}

/// What a game is made for, a console or a PC. The platform says which titles are its games; an
/// engine says how one runs.
///
/// A title carries its platform: `PSP-ULUS10041` is a PSP game. A title no platform claims belongs
/// to one this version doesn't know.
public struct GamePlatform: Registrable {
    /// A saved game's file keeps its title in 24 bytes, the last of them zero.
    public static let longestTitle = 23

    /// Looks for a game's art where the platform's games are listed, and writes it to a file. False
    /// when nobody has it; throws when that is unknown.
    public typealias FetchArt = @Sendable (ArtKind, TitleID, URL) async throws(Reason) -> Bool

    public let id: GamePlatformID
    public let name: String
    private let prefix: String
    private let fetchArt: FetchArt?
    private let isCode: @Sendable (String) -> Bool

    public var key: GamePlatformID { id }

    /// A platform whose titles start with its id, which is lowercase letters and digits so that no
    /// two platforms' titles can be the same. `isCode` says what may follow.
    public init(id: GamePlatformID, name: String, isCode: @escaping @Sendable (String) -> Bool = { _ in true }, art: FetchArt? = nil) {
        self.init(id: id, name: name, prefix: id.rawValue.uppercased() + "-", isCode: isCode, art: art)
    }

    /// A platform whose titles are its own codes alone, which `isCode` has to tell from any other
    /// platform's. A code with a hyphen in it is never one: that is how the others' titles look.
    public static func unprefixed(id: GamePlatformID, name: String, isCode: @escaping @Sendable (String) -> Bool, art: FetchArt? = nil) -> GamePlatform {
        GamePlatform(id: id, name: name, prefix: "", isCode: isCode, art: art)
    }

    private init(id: GamePlatformID, name: String, prefix: String, isCode: @escaping @Sendable (String) -> Bool, art: FetchArt?) {
        precondition(Self.isCanonical(id), "a platform's id is lowercase letters and digits")
        self.id = id
        self.name = name
        self.prefix = prefix
        fetchArt = art
        self.isCode = isCode
    }

    private static func isCanonical(_ id: GamePlatformID) -> Bool {
        !id.rawValue.isEmpty && id.rawValue.utf8.allSatisfy { (UInt8(ascii: "a")...UInt8(ascii: "z")).contains($0) || (UInt8(ascii: "0")...UInt8(ascii: "9")).contains($0) }
    }

    /// The title of the game the platform itself calls `code`; nil when it can't be one.
    public func title(_ code: String) -> TitleID? {
        let title = TitleID(prefix + code)
        return has(title) ? title : nil
    }

    public func has(_ title: TitleID) -> Bool {
        let code = title.rawValue.dropFirst(prefix.count)
        return title.rawValue.hasPrefix(prefix) && !code.isEmpty && (!prefix.isEmpty || !code.contains("-")) && title.rawValue.utf8.count <= Self.longestTitle
            && TitleTag.accepts(title.rawValue) && isCode(String(code))
    }

    public func art(_ kind: ArtKind, of title: TitleID, to file: URL) async throws(Reason) -> Bool {
        guard let fetchArt, has(title) else { return false }
        return try await fetchArt(kind, title, file)
    }
}

/// What each platform has of its own for one job, found by a game's title.
public struct ByPlatform<Value: Sendable>: Sendable {
    private let values: [(platform: GamePlatform, value: Value)]

    public init(_ values: [(GamePlatform, Value)]) {
        self.values = values.map { (platform: $0.0, value: $0.1) }
    }

    public var isEmpty: Bool { values.isEmpty }

    /// Nil when no platform here claims the title, or several do.
    public subscript(title: TitleID) -> Value? {
        let claiming = values.filter { $0.platform.has(title) }
        return claiming.count == 1 ? claiming[0].value : nil
    }
}

public typealias GamePlatforms = Registry<GamePlatform>

extension Registry where Entry == GamePlatform {
    /// Nil for a title of a platform this version doesn't know, and for one that several claim: a
    /// game's saves and art are never guessed.
    public func platform(of title: TitleID) -> GamePlatform? {
        let claiming = all.filter { $0.has(title) }
        return claiming.count == 1 ? claiming[0] : nil
    }

    /// The title that carries its platform in the name of a file or folder. Bare codes are left to
    /// their engine, which knows the names its own files get.
    public func title(namedBy name: String) -> TitleID? {
        name.split { !($0 == "-" || $0.isASCII && ($0.isLetter || $0.isNumber)) }.lazy.map { TitleID(String($0)) }.first { title in
            title.rawValue.contains("-") && platform(of: title) != nil
        }
    }
}
