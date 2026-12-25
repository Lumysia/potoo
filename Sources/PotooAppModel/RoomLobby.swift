import Foundation
import PotooInterface

public struct RoomLobby: Hashable, Sendable {
    public enum Place: Hashable, Sendable, Identifiable {
        case taken(Seat, link: RoomDiagnostics.Link?)
        case open(Int)

        public var id: String {
            switch self {
            case .taken(let seat, _): "seat-\(seat.number)"
            case .open(let index): "open-\(index)"
            }
        }
    }

    public enum Status: Hashable, Sendable {
        case connecting
        case waitingForPlayers
        case ready(players: Int)
        case reaching([String])
        case findingSession
        case playing(players: Int)

        public var isSettling: Bool {
            switch self {
            case .connecting, .reaching, .findingSession: true
            case .waitingForPlayers, .ready, .playing: false
            }
        }
    }

    public enum Start: Hashable, Sendable {
        case running
        case ready
        case notYet(Blocker)
    }

    public enum Blocker: Hashable, Sendable {
        case connecting
        case otherGame
    }

    public let places: [Place]
    public let players: Int
    public let capacity: Int?
    public let status: Status
    public let start: Start

    public init(state: RoomState, diagnostics: RoomDiagnostics?, session: ActiveSession?) {
        let seats = state.seats.seats
        let links = Dictionary((diagnostics?.links ?? []).map { ($0.seat, $0) }, uniquingKeysWith: { first, _ in first })
        capacity = state.capacity
        let open = max(0, (capacity ?? 0) - seats.count)
        places = seats.map { Place.taken($0, link: links[$0.number]) } + (0..<open).map(Place.open)
        players = seats.count
        let isPlaying = session?.room == state.id
        status = Self.status(of: state, diagnostics: diagnostics, isPlaying: isPlaying)
        start = if isPlaying {
            .running
        } else if session != nil {
            .notYet(.otherGame)
        } else if status == .connecting {
            .notYet(.connecting)
        } else {
            .ready
        }
    }

    private static func status(of state: RoomState, diagnostics: RoomDiagnostics?, isPlaying: Bool) -> Status {
        guard let diagnostics, diagnostics.entered else { return .connecting }
        let seated = state.seats.seats.count
        guard isPlaying else { return seated > 1 ? .ready(players: seated) : .waitingForPlayers }
        let seats = state.playingSeats
        let silent = Set(diagnostics.silentPairs(among: seats.map(\.number)).flatMap { [$0.from, $0.to] })
        let unheard = seats.filter { silent.contains($0.number) && $0.number != state.seat }.map(\.name)
        if !unheard.isEmpty { return .reaching(unheard) }
        if diagnostics.matched == false { return .findingSession }
        return .playing(players: seats.count)
    }
}

extension RoomState {
    var playingSeats: [Seat] {
        seats.seats.filter { playing.contains($0.number) || $0.number == seat }
    }
}
