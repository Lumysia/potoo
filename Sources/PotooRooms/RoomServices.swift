import PotooInterface

/// The servers this version has, as one: a room runs those its game needs, and a stream goes to whichever answers on its port.
public actor RoomServices: RoomServer {
    public nonisolated let services: Set<OnlineService>
    private let servers: [any RoomServer]
    private var room: RoomRef?
    private var running: [any RoomServer] = []

    public init(_ servers: [any RoomServer]) {
        self.servers = servers
        services = servers.reduce(into: []) { $0.formUnion($1.services) }
    }

    public func start(_ configuration: RoomServerConfiguration) async throws(Reason) {
        let unknown = configuration.services.subtracting(services)
        guard unknown.isEmpty else { throw Reason.unsupported.with(["service": unknown.map(\.rawValue).sorted().joined(separator: ",")]) }
        if configuration.services.isEmpty || room == configuration.room && !running.isEmpty { return }
        guard room == nil else { throw .busy }
        room = configuration.room
        var started: [any RoomServer] = []
        do throws(Reason) {
            for server in servers where !server.services.isDisjoint(with: configuration.services) {
                try await server.start(configuration)
                started.append(server)
            }
        } catch {
            for server in started { await server.stop() }
            if room == configuration.room { room = nil }
            throw error
        }
        guard room == configuration.room else {
            for server in started { await server.stop() }
            throw .roomClosed
        }
        running = started
    }

    public func stop() async {
        let stopping = running
        running = []
        room = nil
        for server in stopping { await server.stop() }
    }

    public func isRunning() async -> Bool { !running.isEmpty }

    public func connect(from: LANEndpoint, port: UInt16) async throws(Reason) -> any LANStream {
        var refused = Reason.roomServerNotRunning
        for server in running {
            do throws(Reason) {
                return try await server.connect(from: from, port: port)
            } catch {
                refused = error
                guard error.code == Reason.notFound.code else { throw error }
            }
        }
        throw refused
    }

    public nonisolated func responder(for lan: LANPlan, services: Set<OnlineService>) -> any LANResponder {
        FirstResponder(responders: servers.filter { !$0.services.isDisjoint(with: services) }.map { $0.responder(for: lan, services: services) })
    }

    public func matched() async -> Set<RoomServerPlayer> {
        var players: Set<RoomServerPlayer> = []
        for server in running { players.formUnion(await server.matched()) }
        return players
    }

    public func keep(_ records: [KeptRecord]) async {
        for server in running { await server.keep(records) }
    }

    public nonisolated func kept() -> AsyncStream<KeptRecord> {
        Self.merged(servers.map { $0.kept() })
    }

    public nonisolated func score(in record: KeptRecord) -> RecordedScore? {
        servers.lazy.compactMap { $0.score(in: record) }.first
    }

    public func showOwnScoresOnly(_ ownOnly: Bool, account: String) async {
        for server in running { await server.showOwnScoresOnly(ownOnly, account: account) }
    }

    public func setFriends(_ friends: Set<String>, of account: String) async {
        for server in running { await server.setFriends(friends, of: account) }
    }

    public nonisolated func logs() -> AsyncStream<RoomServerLog> {
        Self.merged(servers.map { $0.logs() })
    }

    private static func merged<Element: Sendable>(_ streams: [AsyncStream<Element>]) -> AsyncStream<Element> {
        if streams.count == 1 { return streams[0] }
        let (merged, into) = AsyncStream<Element>.makeStream()
        let forwarding = Task {
            await withTaskGroup(of: Void.self) { group in
                for stream in streams {
                    group.addTask { for await element in stream { into.yield(element) } }
                }
            }
            into.finish()
        }
        into.onTermination = { _ in forwarding.cancel() }
        return merged
    }
}

private struct FirstResponder: LANResponder {
    let responders: [any LANResponder]

    func fromGame(_ datagram: LANDatagram) -> [LANRoute]? {
        for responder in responders {
            if let routes = responder.fromGame(datagram) { return routes }
        }
        return nil
    }

    func fromRoom(_ datagram: LANDatagram) -> [LANRoute]? {
        for responder in responders {
            if let routes = responder.fromRoom(datagram) { return routes }
        }
        return nil
    }
}
