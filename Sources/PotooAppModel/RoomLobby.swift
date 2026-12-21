import Foundation
import PotooInterface

/// What a room's page shows at a glance, worked out from the room, its connection checks and
/// the session this device runs: the seats with the open ones after them, one line for where
/// the room stands, and whether the host can start the game now.
public struct RoomLobby: Hashable, Sendable {
    public enum Place: Hashable, Sendable, Identifiable {
        case taken(Seat, link: RoomDiagnostics.Link?)
        /// A seat nobody has taken yet, numbered among the open ones.
        case open(Int)

        public var id: String {
            switch self {
            case .taken(let seat, _): "seat-\(seat.number)"
            case .open(let index): "open-\(index)"
            }
        }
    }

    public enum Status: Hashable, Sendable {
        /// This device hasn't taken its seat yet.
        case connecting
        /// Only the host is in, and the game hasn't started.
        case waitingForPlayers
        /// Others are in, and the game hasn't started here.
        case ready(players: Int)
        /// While the game runs, the other seats some seat hasn't heard from yet, by name.
        case reaching([String])
        /// The game runs but hasn't found its session on the room server yet.
        case findingSession
        case playing(players: Int)

        /// Whether the line names something still settling, so the page offers its details.
        public var isSettling: Bool {
            switch self {
            case .connecting, .reaching, .findingSession: true
            case .waitingForPlayers, .ready, .playing: false
            }
        }
    }

    public enum Start: Hashable, Sendable {
        /// A guest's room is started by its host.
        case hostStarts
        /// The game already runs in this room on this device.
        case running
        case ready
        case notYet(Blocker)
    }

    public enum Blocker: Hashable, Sendable {
        case connecting
        /// Another game runs on this device.
        case otherGame
    }

    public let places: [Place]
    public let players: Int
    /// The room's size; nil where this device doesn't know it, as a guest, since only the host
    /// does.
    public let capacity: Int?
    public let status: Status
    public let start: Start

    public init(state: RoomState, diagnostics: RoomDiagnostics?, session: ActiveSession?) {
        let seats = state.seats.seats
        let links = Dictionary((diagnostics?.links ?? []).map { ($0.seat, $0) }, uniquingKeysWith: { first, _ in first })
        capacity = state.isHost ? state.spec.capacity : nil
        let open = max(0, (capacity ?? 0) - seats.count)
        places = seats.map { Place.taken($0, link: links[$0.number]) } + (0..<open).map(Place.open)
        players = seats.count
        let isPlaying = session?.room == state.id
        status = Self.status(seats: seats, diagnostics: diagnostics, isPlaying: isPlaying, ownSeat: state.seat)
        start = if !state.isHost {
            .hostStarts
        } else if isPlaying {
            .running
        } else if session != nil {
            .notYet(.otherGame)
        } else if status == .connecting {
            .notYet(.connecting)
        } else {
            .ready
        }
    }

    private static func status(seats: [Seat], diagnostics: RoomDiagnostics?, isPlaying: Bool, ownSeat: Int?) -> Status {
        guard let diagnostics, diagnostics.entered else { return .connecting }
        guard isPlaying else { return seats.count > 1 ? .ready(players: seats.count) : .waitingForPlayers }
        let silent = Set(diagnostics.silentPairs(among: seats.map(\.number)).flatMap { [$0.from, $0.to] })
        let unheard = seats.filter { silent.contains($0.number) && $0.number != ownSeat }.map(\.name)
        if !unheard.isEmpty { return .reaching(unheard) }
        if diagnostics.matched == false { return .findingSession }
        return .playing(players: seats.count)
    }
}
