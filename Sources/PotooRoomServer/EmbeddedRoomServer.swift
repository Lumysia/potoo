#if canImport(RoomServerKit)
import Foundation
import PotooInterface
import PotooLoopback
import RoomServerKit

public actor EmbeddedRoomServer: PotooInterface.RoomServer {
    public nonisolated let services: Set<OnlineService> = [.nex, .npln]
    private var running: (room: RoomRef, port: UInt16)?
    private let hub = EventHub<RoomServerLog>()
    private let changes = EventHub<PotooInterface.KeptRecord>(keepingNewest: 4096)
    private let queue = DispatchQueue(label: "potoo.room-server")

    public init() {}

    public func start(_ configuration: RoomServerConfiguration) async throws(Reason) {
        if let running {
            guard running.room == configuration.room else { throw .busy }
            return
        }
        guard let title = UInt64(configuration.title.rawValue, radix: 16) else { throw Reason.malformed.with(["title": configuration.title.rawValue]) }
        let hub = hub
        let changes = changes
        let started = RoomServerKit.RoomServer.start(titleID: title, log: { line in
            guard let event = PlayerlessLines.event(from: line) else { return }
            hub.send(RoomServerLog(at: Date(), event: event))
        }, kept: { record in
            changes.send(PotooInterface.KeptRecord(account: Self.account(record.account), key: record.key, value: record.value))
        })
        guard let port = started else { throw .unexpected }
        running = (configuration.room, port)
    }

    public func stop() async {
        guard running != nil else { return }
        RoomServerKit.RoomServer.stop()
        running = nil
    }

    public func isRunning() async -> Bool { running != nil }

    public func connect(from: LANEndpoint, port: UInt16) async throws(Reason) -> any LANStream {
        guard let running else { throw .roomServerNotRunning }
        guard port == RoomServerKit.RoomServer.gamePort else { throw .notFound }
        guard let stream = Loopback.connect(to: running.port, queue: queue) else { throw .roomServerNotRunning }
        return stream
    }

    public nonisolated func responder(for lan: LANPlan, services: Set<OnlineService>) -> any LANResponder {
        RoomResponder(lan)
    }

    public func matched() async -> Set<RoomServerPlayer> {
        guard running != nil else { return [] }
        return Set(RoomServerKit.RoomServer.matched().map { .account(Self.account($0)) })
    }

    public func keep(_ records: [PotooInterface.KeptRecord]) async {
        guard running != nil else { return }
        for record in records {
            guard let account = UInt64(record.account, radix: 16) else { continue }
            RoomServerKit.RoomServer.keep(RoomServerKit.KeptRecord(account: account, key: record.key, value: record.value))
        }
    }

    public nonisolated func score(in record: PotooInterface.KeptRecord) -> RecordedScore? {
        guard let account = UInt64(record.account, radix: 16), let score = KeptScore(RoomServerKit.KeptRecord(account: account, key: record.key, value: record.value)) else { return nil }
        return RecordedScore(board: score.board, name: score.name, value: score.value, order: score.lowerIsBetter.map { $0 ? .lowestFirst : .highestFirst }, made: score.time)
    }

    public func showOwnScoresOnly(_ ownOnly: Bool, account: String) async {
        guard running != nil, let account = UInt64(account, radix: 16) else { return }
        _ = RoomServerKit.RoomServer.showOwnScoresOnly(ownOnly, account: account)
    }

    public func setFriends(_ friends: Set<String>, of account: String) async {
        guard running != nil, let account = UInt64(account, radix: 16) else { return }
        RoomServerKit.RoomServer.setFriends(Set(friends.compactMap { UInt64($0, radix: 16) }), account: account)
    }

    public nonisolated func kept() -> AsyncStream<PotooInterface.KeptRecord> {
        changes.subscribe()
    }

    private static func account(_ number: UInt64) -> String {
        String(format: "%016llx", number)
    }

    public nonisolated func logs() -> AsyncStream<RoomServerLog> {
        hub.subscribe()
    }
}
#endif
