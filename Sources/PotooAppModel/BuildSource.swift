import Foundation
import PotooInterface

public struct BuildSource: Identifiable, Hashable, Sendable {
    public enum Kind: Hashable, Sendable {
        case host(HostEntry)
        case thisMac(HostEntry)
        case asked
        case folder(name: String, bytes: Int64)
    }

    public var id: PersonRef
    public var name: String
    public var kind: Kind
    public var games: [LibraryEntry]
    /// What the host builds with; empty until it has shared its games.
    public var engines: [EngineOffer]

    public init(id: PersonRef, name: String, kind: Kind, games: [LibraryEntry], engines: [EngineOffer] = []) {
        self.id = id
        self.name = name
        self.kind = kind
        self.games = games
        self.engines = engines
    }
}

public struct SourceRemoval: Identifiable, Hashable, Sendable {
    public var source: BuildSource
    public var moves: [PlayChoice]

    public var id: PersonRef { source.id }

    public init(source: BuildSource, moves: [PlayChoice]) {
        self.source = source
        self.moves = moves
    }
}
