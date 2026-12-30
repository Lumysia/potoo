/// What a game is made for, a console or a PC. The platform says which titles are its games; an
/// engine says how one runs.
///
/// A title carries its platform: `PSP-ULUS10041` is a PSP game. A title no platform claims belongs
/// to one this version doesn't know.
public struct GamePlatform: Registrable {
    /// A saved game's file keeps its title in 24 bytes, the last of them zero.
    public static let longestTitle = 23

    public let id: GamePlatformID
    public let name: String
    private let prefix: String
    private let isCode: @Sendable (String) -> Bool

    public var key: GamePlatformID { id }

    /// A platform whose titles start with its id, which is lowercase letters and digits so that no
    /// two platforms' titles can be the same. `isCode` says what may follow.
    public init(id: GamePlatformID, name: String, isCode: @escaping @Sendable (String) -> Bool = { _ in true }) {
        self.init(id: id, name: name, prefix: id.rawValue.uppercased() + "-", isCode: isCode)
    }

    /// A platform whose titles are its own codes alone, which `isCode` has to tell from any other
    /// platform's. A code with a hyphen in it is never one: that is how the others' titles look.
    public static func unprefixed(id: GamePlatformID, name: String, isCode: @escaping @Sendable (String) -> Bool) -> GamePlatform {
        GamePlatform(id: id, name: name, prefix: "", isCode: isCode)
    }

    private init(id: GamePlatformID, name: String, prefix: String, isCode: @escaping @Sendable (String) -> Bool) {
        precondition(Self.isCanonical(id), "a platform's id is lowercase letters and digits")
        self.id = id
        self.name = name
        self.prefix = prefix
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
}
