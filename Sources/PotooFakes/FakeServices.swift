import Foundation
import PotooInterface
import Synchronization

/// One iCloud account's saves, shared by the fakes of every device signed in to it.
public actor FakeSaveCloud: SaveCloud {
    private var state: SaveCloudStatus
    private var saves: [String: (version: SaveVersion, data: Data)] = [:]
    private var conflicting: [String: [SaveVersion]] = [:]
    private let hub = EventHub<TitleID>()

    public init(account: String = "fake-account") {
        state = .available(account: account)
    }

    public func status() async -> SaveCloudStatus { state }

    public func setStatus(_ status: SaveCloudStatus) {
        state = status
    }

    public func folder(of title: TitleID) async throws(Reason) -> URL {
        guard case .available = state else { throw Reason("cloud-unavailable") }
        return URL(fileURLWithPath: "/fake-cloud/\(title)")
    }

    public func latest(of title: TitleID, slot: UserSlot) async throws(Reason) -> SaveVersion? {
        guard case .available = state else { throw Reason("cloud-unavailable") }
        return saves[Self.key(title, slot)]?.version
    }

    public func conflicts(of title: TitleID, slot: UserSlot) async throws(Reason) -> [SaveVersion] {
        conflicting[Self.key(title, slot)] ?? []
    }

    public func keep(_ version: SaveVersion, of title: TitleID, slot: UserSlot) async throws(Reason) {
        conflicting[Self.key(title, slot)] = nil
        hub.send(title)
    }

    public nonisolated func changes() -> AsyncStream<TitleID> {
        hub.subscribe()
    }

    func upload(_ data: Data, version: SaveVersion, of title: TitleID, slot: UserSlot) {
        saves[Self.key(title, slot)] = (version, data)
        hub.send(title)
    }

    func download(_ title: TitleID, slot: UserSlot) -> (version: SaveVersion, data: Data)? {
        saves[Self.key(title, slot)]
    }

    private static func key(_ title: TitleID, _ slot: UserSlot) -> String {
        "\(title)/\(slot.rawValue)"
    }
}

/// A room server that only records what it was asked to do.
public actor FakeRoomServer: RoomServer {
    public private(set) var configuration: RoomServerConfiguration?
    private let hub = EventHub<RoomServerLog>()

    public init() {}

    public func start(_ configuration: RoomServerConfiguration) async throws(Reason) {
        guard self.configuration == nil else { throw .busy }
        self.configuration = configuration
        hub.send(RoomServerLog(at: Date(), event: "started"))
    }

    public func update(_ seats: SeatTable) async throws(Reason) {
        guard configuration != nil else { throw Reason("not-running") }
        configuration?.seats = seats
        hub.send(RoomServerLog(at: Date(), event: "seats v\(seats.version)"))
    }

    public func stop() async {
        configuration = nil
        hub.send(RoomServerLog(at: Date(), event: "stopped"))
    }

    public func isRunning() async -> Bool { configuration != nil }

    public nonisolated func logs() -> AsyncStream<RoomServerLog> {
        hub.subscribe()
    }
}

/// App folders under a fresh temporary directory, with a settable amount of free space.
public final class FakeStorage: AppStorage {
    public let root: URL
    private let free: Mutex<Int64>

    public init(availableBytes: Int64 = 100_000_000_000) {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("potoo-fake-\(UUID().uuidString)")
        free = Mutex(availableBytes)
    }

    public func folder(_ folder: AppFolder) -> URL {
        root.appendingPathComponent(folder.rawValue)
    }

    public func availableBytes() async throws(Reason) -> Int64 {
        free.withLock { $0 }
    }

    public func setAvailableBytes(_ bytes: Int64) {
        free.withLock { $0 = bytes }
    }

    /// Deletes everything under `root`.
    public func removeAll() {
        try? FileManager.default.removeItem(at: root)
    }
}

/// Keeps the notifications posted, for tests and previews to read.
public actor FakeNotifier: Notifier {
    public private(set) var posted: [AppNotification] = []

    public init() {}

    public func post(_ notification: AppNotification) async {
        posted.removeAll { $0.id == notification.id }
        posted.append(notification)
    }

    public func withdraw(_ id: String) async {
        posted.removeAll { $0.id == id }
    }
}

public final class FakeDeviceStatus: DeviceStatus {
    public let device: DeviceInfo
    private let thermal = Mutex(ThermalState.nominal)
    private let hub = EventHub<ThermalState>()

    public init(device: DeviceInfo) {
        self.device = device
    }

    public func thermalState() async -> ThermalState {
        thermal.withLock { $0 }
    }

    public func thermalChanges() -> AsyncStream<ThermalState> {
        hub.subscribe()
    }

    public func setThermalState(_ state: ThermalState) {
        thermal.withLock { $0 = state }
        hub.send(state)
    }
}

public final class FakeControllers: GameControllers {
    private let controllers: Mutex<[ControllerInfo]>
    private let hub = EventHub<[ControllerInfo]>()

    public init(_ controllers: [ControllerInfo] = []) {
        self.controllers = Mutex(controllers)
    }

    public func connected() async -> [ControllerInfo] {
        controllers.withLock { $0 }
    }

    public func changes() -> AsyncStream<[ControllerInfo]> {
        hub.subscribe()
    }

    public func set(_ connected: [ControllerInfo]) {
        controllers.withLock { $0 = connected }
        hub.send(connected)
    }
}
