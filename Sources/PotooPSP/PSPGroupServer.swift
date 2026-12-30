import Foundation
import PotooInterface

extension Identifier where Tag == OnlineServiceTag {
    /// What finds the consoles near each other for a PSP game's ad hoc mode.
    public static let pspAdhoc: OnlineService = "psp-adhoc"
}

/// Plays PPSSPP's ad hoc server (adhocctl, version 1) for one room: it keeps the groups that PSP games open and join, and tells the members each other's addresses. What they then say to each other goes over the room's LAN.
public actor PSPGroupServer: RoomServer {
    public static let port: UInt16 = 27312

    private struct Member {
        var address: LANAddress
        var toGame: ChunkInbox
        var buffer = Data()
        var login: PSPGroupMessage.Login?
        var group: GroupID?
    }

    private struct GroupID: Hashable {
        var game: Data
        var name: Data
    }

    private struct Group {
        var bssid = PSPNetworkAddress.random()
        var members: [Int] = []
    }

    public nonisolated let services: Set<OnlineService> = [.pspAdhoc]
    private var room: RoomRef?
    private var members: [Int: Member] = [:]
    private var groups: [GroupID: Group] = [:]
    private var next = 0
    private let told = EventHub<RoomServerLog>()

    public init() {}

    public func start(_ configuration: RoomServerConfiguration) async throws(Reason) {
        guard room == nil || room == configuration.room else { throw .busy }
        room = configuration.room
    }

    public func stop() async {
        for member in members.values { member.toGame.arrive(nil) }
        members = [:]
        groups = [:]
        room = nil
    }

    public func isRunning() async -> Bool { room != nil }

    public func connect(from: LANEndpoint, port: UInt16) async throws(Reason) -> any LANStream {
        guard room != nil else { throw .roomServerNotRunning }
        guard port == Self.port else { throw .notFound }
        for (id, member) in members where member.address == from.address { drop(id) }
        next += 1
        let id = next, toGame = ChunkInbox(), fromGame = ChunkInbox()
        members[id] = Member(address: from.address, toGame: toGame)
        Task { [weak self] in
            while let bytes = await fromGame.receive() { await self?.received(bytes, from: id) }
            await self?.drop(id)
        }
        return Connection(toGame: toGame, fromGame: fromGame)
    }

    public nonisolated func responder(for lan: LANPlan, services: Set<OnlineService>) -> any LANResponder { NoResponder() }

    public func matched() async -> Set<RoomServerPlayer> {
        Set(groups.values.filter { $0.members.count > 1 }.flatMap(\.members).compactMap { members[$0].map { .address($0.address) } })
    }

    public func keep(_ records: [KeptRecord]) async {}
    public nonisolated func kept() -> AsyncStream<KeptRecord> { AsyncStream { $0.finish() } }
    public nonisolated func score(in record: KeptRecord) -> RecordedScore? { nil }
    public func showOwnScoresOnly(_ ownOnly: Bool, account: String) async {}
    public func setFriends(_ friends: Set<String>, of account: String) async {}
    public nonisolated func logs() -> AsyncStream<RoomServerLog> { told.subscribe() }

    private func received(_ bytes: Data, from id: Int) {
        members[id]?.buffer.append(bytes)
        while let buffer = members[id]?.buffer, !buffer.isEmpty {
            guard let length = PSPGroupMessage.length(of: buffer) else { return drop(id) }
            guard buffer.count >= length else { return }
            members[id]?.buffer = Data(buffer.dropFirst(length))
            guard let message = PSPGroupMessage(buffer.prefix(length)), take(message, from: id) else { return drop(id) }
        }
    }

    /// False when it may not ask that now, which ends its connection.
    private func take(_ message: PSPGroupMessage, from id: Int) -> Bool {
        guard let member = members[id] else { return false }
        guard let login = member.login else {
            switch message {
            case .ping:
                return true
            case .login(let login):
                guard login.console == PSPNetworkAddress(of: member.address) else {
                    say("psp login phase=refused reason=address")
                    return false
                }
                members[id]?.login = login
                return true
            default:
                return false
            }
        }
        switch message {
        case .ping:
            return true
        case .login:
            return false
        case .connect(let name):
            guard member.group == nil else { return false }
            join(GroupID(game: login.game, name: name), id, login)
        case .disconnect:
            guard member.group != nil else { return false }
            leave(id)
        case .scan:
            guard member.group == nil else { return false }
            for (group, found) in groups where group.game == login.game { member.toGame.arrive(PSPGroupMessage.found(group.name, found.bssid)) }
            member.toGame.arrive(PSPGroupMessage.scanned)
        case .chat(let text):
            guard let group = member.group else { return true }
            tell(group, but: id, PSPGroupMessage.said(text, by: login))
        }
        return true
    }

    private func join(_ name: GroupID, _ id: Int, _ login: PSPGroupMessage.Login) {
        guard let member = members[id] else { return }
        let group = groups[name, default: Group()]
        for other in group.members {
            guard let peer = members[other], let theirs = peer.login else { continue }
            peer.toGame.arrive(PSPGroupMessage.joined(login, at: member.address))
            member.toGame.arrive(PSPGroupMessage.joined(theirs, at: peer.address))
        }
        member.toGame.arrive(PSPGroupMessage.connected(to: group.bssid))
        members[id]?.group = name
        groups[name] = Group(bssid: group.bssid, members: group.members + [id])
        say("psp group phase=joined members=\(group.members.count + 1)")
    }

    private func leave(_ id: Int) {
        guard let member = members[id], let name = member.group else { return }
        members[id]?.group = nil
        groups[name]?.members.removeAll { $0 == id }
        let left = groups[name]?.members.count ?? 0
        if left == 0 { groups[name] = nil }
        tell(name, but: id, PSPGroupMessage.left(member.address))
        say("psp group phase=left members=\(left)")
    }

    private func drop(_ id: Int) {
        leave(id)
        members.removeValue(forKey: id)?.toGame.arrive(nil)
    }

    private func tell(_ group: GroupID, but id: Int, _ message: Data) {
        for other in groups[group]?.members ?? [] where other != id { members[other]?.toGame.arrive(message) }
    }

    private func say(_ event: String) {
        told.send(RoomServerLog(at: Date(), event: event))
    }

    private struct Connection: LANStream {
        let toGame: ChunkInbox
        let fromGame: ChunkInbox

        func receive() async -> Data? { await toGame.receive() }
        func send(_ data: Data) async throws(Reason) { fromGame.arrive(data) }
        func finish() async { fromGame.arrive(nil) }
        func close() async {
            fromGame.arrive(nil)
            toGame.end()
        }
    }

    private struct NoResponder: LANResponder {
        func fromGame(_ datagram: LANDatagram) -> [LANRoute]? { nil }
        func fromRoom(_ datagram: LANDatagram) -> [LANRoute]? { nil }
    }
}
