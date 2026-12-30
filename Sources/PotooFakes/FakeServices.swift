import Foundation
import PotooInterface
import PotooTestSupport
import Synchronization

public actor FakeSaveCloud: SaveCloud {
    private var state = SaveCloudStatus.available
    private var isLost = false
    private var saves: [String: (version: SaveVersion, data: Data)] = [:]
    private var lineages: [String: [DeviceRef: [SaveLineageEntry]]] = [:]
    private var joint: [TitleID: (save: FakeJointSave, history: [SaveLineageEntry])] = [:]
    private var unowned: [TitleID: (save: Data, history: [SaveLineageEntry])] = [:]
    private var heldDevices: Set<DeviceRef> = []
    private var refusedHistory: Set<TitleID> = []
    private var refusesMending = false
    private var afterHistory: (@Sendable () async -> Void)?
    private var refusesEntries = false
    private var damagedHistory: [TitleID: Set<DeviceRef>] = [:]
    private var damagedSaves: [String: Digest] = [:]
    private let hub = EventHub<TitleID>()
    public private(set) var downloaded: [TitleID] = []
    private var holdsDownloads = false
    private var heldDownloads: [CheckedContinuation<Void, Never>] = []

    public nonisolated let name: String

    /// Clouds a player changes between need names of their own.
    public init(name: String = "fake-cloud") {
        self.name = name
    }

    private nonisolated func folder(of title: TitleID) -> URL { URL(fileURLWithPath: "/\(name)/\(title)") }

    nonisolated func holds(_ place: SaveCloudPlace) -> Bool { place.saves.values.contains { $0.folder.path.hasPrefix("/\(name)/") } }

    public func titles() async throws(Reason) -> Set<TitleID> {
        guard case .available = state else { throw .cloudUnavailable }
        let keys = Set(saves.keys).union(damagedSaves.keys).union(lineages.keys)
        return Set(keys.map { TitleID(String($0.prefix { $0 != "/" })) }).union(unowned.keys)
    }

    public func status() async -> SaveCloudStatus { isLost ? .unavailable(.offline) : state }

    /// The connection ends in the middle of something: what is asked next says so, though a place found before still works.
    public func loseConnection(_ lost: Bool) {
        isLost = lost
    }

    public func setStatus(_ status: SaveCloudStatus) {
        state = status
    }

    public func place(of title: TitleID, people: [UserSlot: PersonRef], device: PersonRef?) async throws(Reason) -> SaveCloudPlace {
        guard case .available = state else { throw .cloudUnavailable }
        let folder = folder(of: title)
        return SaveCloudPlace(folder: folder, people: people, device: device.map { SaveCloudPlace.Device(owner: $0, folder: folder.appendingPathComponent("\($0)")) })
    }

    public func unownedDeviceSave(of title: TitleID) async throws(Reason) -> UnownedCloudSave? {
        guard case .available = state else { throw .cloudUnavailable }
        return unowned[title].map { UnownedCloudSave(folder: folder(of: title), history: $0.history) }
    }

    public func setUnownedDevice(_ data: Data, of title: TitleID, history: [SaveLineageEntry]) {
        unowned[title] = (data, history)
    }

    public func unownedDevice(of title: TitleID) -> Data? {
        unowned[title]?.save
    }

    public func download(_ title: TitleID, at place: SaveCloudPlace) async throws(Reason) {
        guard case .available = state else { throw .cloudUnavailable }
        if holdsDownloads { await withCheckedContinuation { heldDownloads.append($0) } }
        downloaded.append(title)
    }

    public func holdDownloads(_ on: Bool) {
        holdsDownloads = on
        guard !on else { return }
        for download in heldDownloads { download.resume() }
        heldDownloads = []
    }

    public var isDownloadHeld: Bool { !heldDownloads.isEmpty }

    public func lineage(of title: TitleID, owner: SaveOwner, as part: SavePart) async throws(Reason) -> SaveLineage {
        guard case .available = state, !refusedHistory.contains(title) else { throw .cloudUnavailable }
        let files = lineages[Self.key(title, owner)] ?? [:]
        if let act = afterHistory {
            afterHistory = nil
            await act()
        }
        return SaveLineage(files.filter { !heldDevices.contains($0.key) }.sorted { $0.key < $1.key }.flatMap(\.value).map { entry in
            var entry = entry
            entry.part = part
            return entry
        }, damaged: damagedHistory[title] ?? [])
    }

    /// The last line `device` wrote can't be read any more.
    public func damageHistory(of title: TitleID, by device: DeviceRef) {
        damagedHistory[title, default: []].insert(device)
        for key in lineages.keys where key.hasPrefix("\(title)") { _ = lineages[key]?[device]?.popLast() }
    }

    /// The file of `device` is an older one again, or gone.
    public func loseHistory(of title: TitleID, by device: DeviceRef, keeping count: Int = 0) {
        for (key, files) in lineages where key.hasPrefix("\(title)") {
            guard let kept = files[device]?.prefix(count) else { continue }
            lineages[key]?[device] = Array(kept)
        }
    }

    public func mend(_ title: TitleID, by device: DeviceRef) async throws(Reason) {
        guard !refusesMending else { throw .cloudUnavailable }
        damagedHistory[title]?.remove(device)
    }

    public func refuseMending(_ refused: Bool) {
        refusesMending = refused
    }

    /// The history can be read but not written.
    public func refuseEntries(_ refused: Bool) {
        refusesEntries = refused
    }

    public func refuseHistory(of title: TitleID, _ refused: Bool) {
        if refused { refusedHistory.insert(title) } else { refusedHistory.remove(title) }
    }

    public func append(_ entries: [SaveLineageEntry], of title: TitleID, owner: SaveOwner, by device: DeviceRef) async throws(Reason) {
        guard !refusesEntries, !refusedHistory.contains(title) else { throw .cloudUnavailable }
        let key = Self.key(title, owner), known = lineages[key]?[device] ?? []
        let new = entries.filter { !known.contains($0) }
        guard !new.isEmpty else { return }
        lineages[key] = (lineages[key] ?? [:]).merging([device: known + new]) { $1 }
        hub.send(title)
    }

    public func jointSaves(of title: TitleID) async throws(Reason) -> JointCloudSaves? {
        guard case .available = state else { throw .cloudUnavailable }
        return joint[title].map { JointCloudSaves(folder: URL(fileURLWithPath: "/fake-cloud-before/\(title)"), history: $0.history) }
    }

    public func setJointSave(_ save: FakeJointSave, of title: TitleID, history: [SaveLineageEntry]) {
        joint[title] = (save, history)
    }

    public func jointSave(of title: TitleID) -> FakeJointSave? {
        joint[title]?.save
    }

    public nonisolated func changes() -> AsyncStream<TitleID> {
        hub.subscribe()
    }

    /// The entries in the file of `device`.
    public func lineageFile(of device: DeviceRef, _ title: TitleID, owner: SaveOwner) -> [SaveLineageEntry] {
        lineages[Self.key(title, owner)]?[device] ?? []
    }

    /// Something that happens once, right after a history was read.
    public func afterReadingHistory(_ act: @escaping @Sendable () async -> Void) {
        afterHistory = act
    }

    public func holdLineage(of device: DeviceRef, _ held: Bool) {
        if held { heldDevices.insert(device) } else { heldDevices.remove(device) }
    }

    public func serverKeeps(_ data: Data, version: SaveVersion, of title: TitleID, owner: SaveOwner) {
        saves[Self.key(title, owner)] = (version, data)
        damagedSaves[Self.key(title, owner)] = nil
        hub.send(title)
    }

    /// The save's file is there but can't be read. Each time it is another half of one.
    public func damageSave(of title: TitleID, owner: SaveOwner) {
        saves[Self.key(title, owner)] = nil
        damagedSaves[Self.key(title, owner)] = Digest("half-\(UUID().uuidString)")
        hub.send(title)
    }

    func damage(of title: TitleID, owner: SaveOwner) -> Digest? {
        damagedSaves[Self.key(title, owner)]
    }

    func replace(_ title: TitleID, owner: SaveOwner, ifCurrent expected: Digest?, damage: Digest? = nil, with data: Data, version: SaveVersion) -> Bool {
        guard case .available = state, saves[Self.key(title, owner)]?.version.digest == expected, self.damage(of: title, owner: owner) == damage else { return false }
        saves[Self.key(title, owner)] = (version, data)
        damagedSaves[Self.key(title, owner)] = nil
        hub.send(title)
        return true
    }

    public func stored(_ title: TitleID, owner: SaveOwner) -> (version: SaveVersion, data: Data)? {
        guard case .available = state else { return nil }
        return saves[Self.key(title, owner)]
    }

    private static func key(_ title: TitleID, _ owner: SaveOwner) -> String {
        switch owner {
        case .device(let person): "\(title)/\(person)/device"
        case .person(let person): "\(title)/\(person)"
        }
    }
}

public actor FakeRoomServer: RoomServer {
    public static let gamePort: UInt16 = 443
    public static let natCheckPort: UInt16 = 10025

    public nonisolated let services: Set<OnlineService>
    private let port: UInt16
    public private(set) var configuration: RoomServerConfiguration?
    public private(set) var clients: [any LANStream] = []
    public private(set) var callers: [LANEndpoint] = []
    private var matchedPlayers: Set<RoomServerPlayer> = []
    public private(set) var held: [KeptRecord] = []
    public private(set) var seeingOwnOnly: Set<String> = []
    public private(set) var friends: [String: Set<String>] = [:]
    private let hub = EventHub<RoomServerLog>()
    private let changes = EventHub<KeptRecord>(keepingNewest: 4096)

    public init(services: Set<OnlineService> = [.nex, .npln], port: UInt16 = gamePort) {
        self.services = services
        self.port = port
    }

    public func start(_ configuration: RoomServerConfiguration) async throws(Reason) {
        guard self.configuration == nil else { throw .busy }
        self.configuration = configuration
        hub.send(RoomServerLog(at: Date(), event: "started"))
    }

    public func stop() async {
        configuration = nil
        matchedPlayers = []
        held = []
        seeingOwnOnly = []
        friends = [:]
        hub.send(RoomServerLog(at: Date(), event: "stopped"))
    }

    public func isRunning() async -> Bool { configuration != nil }

    public func connect(from: LANEndpoint, port: UInt16) throws(Reason) -> any LANStream {
        guard configuration != nil else { throw .roomServerNotRunning }
        guard port == self.port else { throw .notFound }
        let (server, client) = MemoryLANStream.pair()
        clients.append(server)
        callers.append(from)
        return client
    }

    public nonisolated func responder(for lan: LANPlan, services: Set<OnlineService>) -> any LANResponder {
        FakeResponder(natCheck: Set(lan.natCheck))
    }

    public func matched() -> Set<RoomServerPlayer> { matchedPlayers }

    public func match(_ accounts: Set<String>) {
        match(players: Set(accounts.map { .account($0) }))
    }

    public func match(players: Set<RoomServerPlayer>) {
        if configuration != nil { matchedPlayers = players }
    }

    public func log(_ event: String) {
        if configuration != nil { hub.send(RoomServerLog(at: Date(), event: event)) }
    }

    public func keep(_ records: [KeptRecord]) {
        guard configuration != nil else { return }
        for record in records { hold(record) }
    }

    public func change(_ record: KeptRecord) {
        guard configuration != nil else { return }
        hold(record)
        changes.send(record)
    }

    private func hold(_ record: KeptRecord) {
        held.removeAll { $0.account == record.account && $0.key == record.key }
        if record.value != nil { held.append(record) }
    }

    public func showOwnScoresOnly(_ ownOnly: Bool, account: String) {
        guard configuration != nil else { return }
        if ownOnly { seeingOwnOnly.insert(account) } else { seeingOwnOnly.remove(account) }
    }

    public func setFriends(_ friends: Set<String>, of account: String) {
        guard configuration != nil else { return }
        self.friends[account] = friends
    }

    public static func score(_ value: Int64, on board: String, account: String, order: ScoreOrder? = nil) -> KeptRecord {
        KeptRecord(account: account, key: "score/\(board)", value: Data("\(value) \(order?.rawValue ?? "")".utf8))
    }

    public nonisolated func score(in record: KeptRecord) -> RecordedScore? {
        guard record.key.hasPrefix("score/"), let value = record.value else { return nil }
        let board = String(record.key.dropFirst("score/".count))
        let parts = String(decoding: value, as: UTF8.self).split(separator: " ")
        guard let score = parts.first.flatMap({ Int64($0) }) else { return nil }
        return RecordedScore(board: board, name: board, value: score, order: parts.count > 1 ? ScoreOrder(rawValue: String(parts[1])) : nil)
    }

    public nonisolated func kept() -> AsyncStream<KeptRecord> {
        changes.subscribe()
    }

    public nonisolated func logs() -> AsyncStream<RoomServerLog> {
        hub.subscribe()
    }
}

struct FakeResponder: LANResponder {
    let natCheck: Set<LANAddress>

    func fromGame(_ datagram: LANDatagram) -> [LANRoute]? {
        guard natCheck.contains(datagram.to.address), datagram.to.port == FakeRoomServer.natCheckPort else { return nil }
        return [.game(LANDatagram(from: datagram.to, to: datagram.from, payload: datagram.payload))]
    }

    func fromRoom(_ datagram: LANDatagram) -> [LANRoute]? { nil }
}

public final class FakeStorage: AppStorage {
    private struct Hold {
        var on = false
        var waiting: [CheckedContinuation<Void, Never>] = []
    }

    private let temporary = TemporaryFolder("potoo-fake")
    private let free: Mutex<Int64>
    private let hold = Mutex(Hold())

    public init(availableBytes: Int64 = 100_000_000_000) {
        free = Mutex(availableBytes)
    }

    public var root: URL { temporary.url }

    public func folder(_ folder: AppFolder) -> URL {
        root.appendingPathComponent(folder.rawValue)
    }

    public func availableBytes(in folder: AppFolder) async throws(Reason) -> Int64 {
        await withCheckedContinuation { (check: CheckedContinuation<Void, Never>) in
            let waits = hold.withLock { hold in
                if hold.on { hold.waiting.append(check) }
                return hold.on
            }
            if !waits { check.resume() }
        }
        return free.withLock { $0 }
    }

    public func holdSpaceChecks(_ on: Bool) {
        let released = hold.withLock { hold in
            hold.on = on
            defer { if !on { hold.waiting = [] } }
            return on ? [] : hold.waiting
        }
        for check in released { check.resume() }
    }

    public var heldSpaceChecks: Int {
        hold.withLock { $0.waiting.count }
    }

    public func setAvailableBytes(_ bytes: Int64) {
        free.withLock { $0 = bytes }
    }
}

public actor FakeNotifier: Notifier {
    public private(set) var posted: [AppNotification] = []
    public private(set) var badge: Int?
    private var decided: NoticePermission?
    private var answer = NoticePermission.allowed
    private var token: Data?
    private var tokenListeners: [AsyncStream<Data>.Continuation] = []

    public init() {}

    public func post(_ notification: AppNotification) async {
        posted.removeAll { $0.thread == notification.thread }
        guard decided == .allowed else { return }
        posted.append(notification)
    }

    public func withdraw(_ thread: String) async {
        posted.removeAll { $0.thread == thread }
    }

    public func badge(_ count: Int) async {
        badge = count
    }

    public func permission() async -> NoticePermission {
        decided ?? .undecided
    }

    public func askPermission() async -> NoticePermission {
        if decided == nil { decided = answer }
        return decided ?? answer
    }

    public func willAnswer(_ permission: NoticePermission) {
        answer = permission
    }

    public func pushTokens() async -> AsyncStream<Data> {
        let (stream, listener) = AsyncStream.makeStream(of: Data.self)
        tokenListeners.append(listener)
        if let token { listener.yield(token) }
        return stream
    }

    /// The system tells the app its token, with the player's permission as it is now.
    public func register(_ token: Data, permission: NoticePermission = .allowed) {
        self.token = token
        decided = permission
        for listener in tokenListeners { listener.yield(token) }
    }

    public func thread(_ thread: String) -> AppNotification? {
        posted.first { $0.thread == thread }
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

    private let online = Mutex(true)
    private let onlineHub = EventHub<Bool>()

    public func connectivity() -> AsyncStream<Bool> {
        let (stream, continuation) = AsyncStream<Bool>.makeStream()
        let changes = onlineHub.subscribe()
        continuation.yield(online.withLock { $0 })
        let task = Task {
            for await change in changes { continuation.yield(change) }
            continuation.finish()
        }
        continuation.onTermination = { _ in task.cancel() }
        return stream
    }

    public func setOnline(_ isOnline: Bool) {
        online.withLock { $0 = isOnline }
        onlineHub.send(isOnline)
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
