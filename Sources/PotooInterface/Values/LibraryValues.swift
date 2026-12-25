import Foundation

/// A game in the device's library, which every player on the device sees and plays.
public struct LibraryEntry: Codable, Hashable, Sendable {
    public var title: TitleID
    public var name: LocalizedText
    /// The build host it came from.
    public var host: PersonRef
    public var added: Date

    public init(title: TitleID, name: LocalizedText, host: PersonRef, added: Date) {
        self.title = title
        self.name = name
        self.host = host
        self.added = added
    }
}

/// How a game is played on this device: version, DLC and mods in order. A device keeps one
/// install per game, so the choice is the device's, the same for every player; the device
/// resolves it into a fixed build manifest for itself.
public struct PlayChoice: Codable, Hashable, Sendable {
    public var title: TitleID
    public var host: PersonRef
    public var base: Digest
    public var update: Digest?
    /// The update's version number as the host listed it; nil for choices made before it was kept.
    public var versionNumber: Int64?
    public var dlc: [Digest]
    public var mods: [ModSelection]
    /// Nil builds with whatever the host builds with.
    public var engine: EnginePick?
    public var chosen: Date

    public init(title: TitleID, host: PersonRef, base: Digest, update: Digest? = nil, versionNumber: Int64? = nil, dlc: [Digest] = [], mods: [ModSelection] = [], engine: EnginePick? = nil, chosen: Date) {
        self.title = title
        self.host = host
        self.base = base
        self.update = update
        self.versionNumber = versionNumber
        self.dlc = dlc
        self.mods = mods
        self.engine = engine
        self.chosen = chosen
    }
}
