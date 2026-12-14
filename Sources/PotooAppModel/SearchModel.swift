import Foundation
import Observation
import PotooInterface
import struct BurrowCore.Person

/// The Search tab: the player's games and friends whose names match what they type.
@Observable
public final class SearchModel {
    public var text = ""

    private let library: LibraryModel
    private let identity: IdentityModel

    public init(library: LibraryModel, identity: IdentityModel) {
        self.library = library
        self.identity = identity
    }

    public var isEmpty: Bool { query.isEmpty }

    public var games: [Game] {
        guard !query.isEmpty else { return [] }
        return library.games.filter { $0.name.localizedStandardContains(query) }.sorted(by: Self.byName(\.name))
    }

    public var people: [Person] {
        guard !query.isEmpty, let burrow = identity.burrow else { return [] }
        return burrow.friends.directory.friends.filter { $0.displayName.localizedStandardContains(query) }.sorted(by: Self.byName(\.displayName))
    }

    private var query: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

    private static func byName<T>(_ name: KeyPath<T, String>) -> (T, T) -> Bool {
        { $0[keyPath: name].localizedStandardCompare($1[keyPath: name]) == .orderedAscending }
    }
}
