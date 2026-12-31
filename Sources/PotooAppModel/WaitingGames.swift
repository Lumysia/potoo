import PotooInterface

/// The games a build host has files of and can't build yet, for one reason.
public struct WaitingGames: Identifiable, Hashable, Sendable {
    public struct ID: Hashable, Sendable {
        var host: PersonRef
        var reason: Reason
    }

    public var host: BuildHost
    public var reason: Reason
    public var names: [String]
    /// Whether the host is the Mac this app runs on.
    public var isHere: Bool

    public var id: ID { ID(host: host.id, reason: reason) }
    /// False while they only wait for the host itself.
    public var needsOwner: Bool { reason.code != Reason.gameFileNotRead.code }

    static func from(_ catalog: HostCatalog?, of host: BuildHost, here: PersonRef?) -> [WaitingGames] {
        Dictionary(grouping: catalog?.waiting ?? [], by: \.reason).map { reason, games in
            WaitingGames(host: host, reason: reason, names: games.map { $0.name.resolved() }.sorted { $0.localizedStandardCompare($1) == .orderedAscending }, isHere: host.id == here)
        }.sorted { ($0.names.first ?? "").localizedStandardCompare($1.names.first ?? "") == .orderedAscending }
    }

    func matching(_ query: SearchQuery) -> WaitingGames? {
        var found = self
        found.names.removeAll { !query.matches($0) }
        return found.names.isEmpty ? nil : found
    }
}
