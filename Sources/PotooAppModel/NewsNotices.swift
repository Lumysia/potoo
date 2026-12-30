import BurrowCore
import Foundation
import Observation
import PotooBurrow
import PotooInterface

public enum SecurityNotice: Hashable, Sendable {
    case friendIdentity(PersonName)
    case ownIdentity
    /// Two copies of one of the player's devices wrote with the same key.
    case copiedDevice(String)
    case addedDevice(String)
}

extension Notices {
    /// Keeps notifications about `moment` away while it is on screen.
    public func keepSeen(_ moment: MomentID, isShown: Bool) async {
        guard isShown else { return }
        momentOnScreen = moment
        await withdraw(Self.thread(of: moment))
        while !Task.isCancelled { try? await Task.sleep(for: .seconds(3600)) }
        if momentOnScreen == moment { momentOnScreen = nil }
    }

    func announce(_ comment: MomentComment, on moment: Moment, by burrow: Burrow) async {
        guard momentOnScreen != moment.id else { return }
        let answered = comment.replyTo.flatMap { id in moment.comments.first { $0.id == id } }
        let notice = Notice.comment(comment, author: burrow.friends.directory.name(of: comment.author), isReply: answered?.author == burrow.identity.me)
        await post(notice, thread: Self.thread(of: moment.id), link: AppRoute.moment(moment.id).url)
    }

    func announceAdding(to group: GroupID, by person: PersonID, on burrow: Burrow) async {
        let directory = burrow.friends.directory
        guard let name = directory.groups[group]?.name else { return }
        await post(.groupAdded(name, by: directory.name(of: person)), thread: "group-added-\(group)", link: AppRoute.groupChat(GroupRef(group)).url)
    }

    func warnOfOwnIdentity() async {
        await post(.security(.ownIdentity), thread: "security-identity", link: AppRoute.me.url)
    }

    func followDeviceRequests(on burrow: Burrow) async {
        var shown: DeviceRequest?
        for await newest in Observations({ burrow.identity.devices.requests.last }) where newest != shown {
            shown = newest
            if let newest {
                await post(.deviceRequest(newest.name), thread: Self.deviceRequestThread, link: AppRoute.devices.url)
            } else {
                await withdraw(Self.deviceRequestThread)
            }
        }
    }

    func followSecurity(on burrow: Burrow, since known: SecurityState) async {
        await withTaskGroup { group in
            group.addTask { await self.followIdentities(on: burrow, since: known.identities) }
            group.addTask { await self.followCopiedDevices(on: burrow) }
            group.addTask { await self.followAddedDevices(on: burrow, since: known.devices) }
        }
    }

    private func followIdentities(on burrow: Burrow, since before: [PersonID: IdentityStatus]) async {
        var known = before
        for await people in Observations({ SecurityState(burrow).identities }) {
            for (person, status) in people where known[person] != status {
                await post(.security(.friendIdentity(burrow.friends.directory.name(of: person))), thread: Self.identityThread(of: person), link: AppRoute.friend(PersonRef(person)).url)
            }
            for person in known.keys where people[person] == nil { await withdraw(Self.identityThread(of: person)) }
            known = people
        }
    }

    private func followCopiedDevices(on burrow: Burrow) async {
        var known: Set<DeviceID> = []
        for await copied in Observations({ burrow.identity.devices.forked.intersection(burrow.identity.devices.all.map(\.id)) }) {
            for device in copied.subtracting(known) {
                await post(.security(.copiedDevice(burrow.deviceName(device))), thread: "copied-device-\(device)", link: AppRoute.devices.url)
            }
            for device in known.subtracting(copied) { await withdraw("copied-device-\(device)") }
            known = copied
        }
    }

    private func followAddedDevices(on burrow: Burrow, since before: Set<DeviceID>) async {
        var known = before
        for await devices in Observations({ SecurityState(burrow).devices }) where devices.contains(burrow.identity.thisDevice) {
            let added = known.contains(burrow.identity.thisDevice) ? devices.subtracting(known) : []
            known = devices
            guard burrow.identity.devices.thisDevice?.isKeeper == false else { continue }
            for device in added {
                try? await Task.sleep(for: settle)
                await post(.security(.addedDevice(burrow.deviceName(device))), thread: "added-device-\(device)", link: AppRoute.devices.url)
            }
        }
    }

    func followRoomRequests() async {
        var known: NowPlaying.Room?
        for await room in Observations({ self.play.now?.room }) {
            if let known, !known.waiting.isEmpty, room?.id != known.id || room?.waiting.isEmpty == true {
                await withdraw(Self.requestThread(of: known.id))
            }
            let before = known?.id == room?.id ? known?.waiting ?? [] : []
            known = room
            guard let room, !room.waiting.isSubset(of: before) else { continue }
            await post(.roomRequest(game: room.gameName), thread: Self.requestThread(of: room.id), link: AppRoute.room(room.id).url)
        }
    }

    private static let deviceRequestThread = "device-request"

    private static func thread(of moment: MomentID) -> String {
        "moment-\(moment)"
    }

    private static func identityThread(of person: PersonID) -> String {
        "identity-\(person)"
    }

    private static func requestThread(of room: RoomRef) -> String {
        "room-request-\(room.rawValue)"
    }
}

/// What a security warning is told against, as it stood when the player's identity opened.
struct SecurityState: Sendable {
    var identities: [PersonID: IdentityStatus]
    var devices: Set<DeviceID>

    @MainActor
    init(_ burrow: Burrow) {
        identities = burrow.friends.directory.people.filter { $0.value.relation == .friend && $0.value.identity != .trusted }.mapValues(\.identity)
        devices = Set(burrow.identity.devices.all.map(\.id))
    }
}

private extension Burrow {
    @MainActor
    func deviceName(_ id: DeviceID) -> String {
        identity.devices.all.first { $0.id == id }?.name ?? ""
    }
}
