#if canImport(RoomServerKit)
import Foundation
import PotooInterface
import PotooLoopback
import RoomServerKit

/// nxroomserver inside the app, through RoomServerKit: one per process, running on the host's
/// device for one room at a time.
public actor EmbeddedRoomServer: PotooInterface.RoomServer {
    private var running: (room: RoomID, port: UInt16)?
    private let hub = EventHub<RoomServerLog>()
    private let queue = DispatchQueue(label: "potoo.room-server")

    public init() {}

    public func start(_ configuration: RoomServerConfiguration) async throws(Reason) {
        if let running {
            guard running.room == configuration.room else { throw .busy }
            return
        }
        guard let title = UInt64(configuration.title.rawValue, radix: 16) else { throw Reason.malformed.with(["title": configuration.title.rawValue]) }
        let hub = hub
        guard let port = RoomServerKit.RoomServer.start(titleID: title, log: { hub.send(RoomServerLog(at: Date(), event: $0)) }) else { throw .unexpected }
        running = (configuration.room, port)
    }

    public func stop() async {
        guard running != nil else { return }
        RoomServerKit.RoomServer.stop()
        running = nil
    }

    public func isRunning() async -> Bool { running != nil }

    public func connect(port: UInt16) async throws(Reason) -> any LANStream {
        guard let running else { throw .roomServerNotRunning }
        guard port == RoomServerKit.RoomServer.gamePort else { throw .notFound }
        guard let stream = Loopback.connect(to: running.port, queue: queue) else { throw .roomServerNotRunning }
        return stream
    }

    public nonisolated func responder(for lan: LANPlan) -> any LANResponder {
        RoomResponder(lan)
    }

    public func matched() async -> Set<String> {
        guard running != nil else { return [] }
        return Set(RoomServerKit.RoomServer.matched().map { String(format: "%016llx", $0) })
    }

    public nonisolated func logs() -> AsyncStream<RoomServerLog> {
        hub.subscribe()
    }
}
#endif
