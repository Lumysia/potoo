import BurrowCore
import Foundation
import Observation
import PotooBell
import PotooBurrow
import PotooInterface

/// Keeps what the notification extension reads in step with the open player.
@MainActor
final class PocketKeeper {
    private static let log = Log("bell")

    private let place: BellPlace
    private let services: AppServices
    private let switches: NotificationsModel

    init(place: BellPlace, services: AppServices) {
        self.place = place
        self.services = services
        switches = NotificationsModel(services: services)
    }

    /// For a player without an identity, which a signed out one is too.
    func clear() async {
        place.forget(services.player)
        openPocket()
        await settleBadge(unread: 0)
    }

    func settleBadge(unread count: Int) async {
        attempt("badge") { () throws(Reason) in try place.pocket.settle(unread: count) }
        await services.system.notifier.badge(count)
    }

    func follow(_ burrow: Burrow) async {
        openPocket()
        place.pocket.dropOldClaims()
        await withTaskGroup { group in
            group.addTask { await self.switches.follow() }
            group.addTask { await self.followPage(of: burrow) }
            group.addTask { await self.followKeys(of: burrow) }
            group.addTask { await self.followBadge(of: burrow) }
        }
    }

    private func followPage(of burrow: Burrow) async {
        let directory = burrow.friends.directory
        var kept: PocketPage?
        for await seen in Observations({ (people: directory.friends.map(Face.init), groups: directory.myGroups, off: self.switches.off) }) {
            var friends: [PocketPage.Contact] = []
            for friend in seen.people {
                friends.append(PocketPage.Contact(id: friend.id, name: friend.name, picture: await picture(of: friend.avatar), isMuted: friend.isMuted))
            }
            var groups: [PocketPage.Group] = []
            for group in seen.groups {
                let avatar = PlayerAvatar(of: group.id, photo: group.avatar)
                groups.append(PocketPage.Group(id: group.id, name: group.name, picture: await picture(of: avatar), isMuted: group.isMuted, members: Set(group.members.map(\.person))))
            }
            let page = PocketPage(player: services.player, name: await playerName(), friends: friends, groups: groups, off: seen.off, takesCalls: services.voice != nil)
            guard page != kept, !Task.isCancelled else { continue }
            attempt("page") { () throws(Reason) in try place.pocket.keep(page) }
            kept = page
        }
    }

    /// Friends seal bells for this device only once it has made its reader.
    private func followKeys(of burrow: Burrow) async {
        for await _ in Observations({ Set(burrow.friends.directory.friends.map(\.id)) }) {
            do {
                let reader = try await burrow.network.bellReader()
                guard !Task.isCancelled else { return }
                try place.secrets.keep(reader, of: services.player)
            } catch {
                Self.log.problem("step=keys reason=\(Reason(error).code)")
            }
        }
    }

    private func followBadge(of burrow: Burrow) async {
        for await count in Observations({ burrow.conversations.list.unreadTotal }) {
            await settleBadge(unread: count)
        }
    }

    private func openPocket() {
        attempt("open") { () throws(Reason) in try place.pocket.open(services.player) }
    }

    private func picture(of avatar: PlayerAvatar) async -> String? {
        let photo = avatar.photo.flatMap { photo in services.system.photos.jpeg(of: photo).map { (photo.fileName, $0) } }
        let name = photo?.0 ?? "\(avatar.animal)-\(avatar.color).jpg"
        if place.pocket.hasPicture(name) { return name }
        let drawn = PlayerAvatar(animal: avatar.animal, color: avatar.color)
        guard let jpeg = if let photo { photo.1 } else { await services.system.pictures.jpeg(of: drawn, side: PlayerPhoto.side) } else { return nil }
        return (try? place.pocket.keep(picture: jpeg, as: name)).map { name }
    }

    private func playerName() async -> String {
        (try? await services.players.all())?.first { $0.id == services.player }?.name ?? ""
    }

    private func attempt(_ step: String, _ work: () throws(Reason) -> Void) {
        do throws(Reason) { try work() } catch { Self.log.problem("step=\(step) reason=\(error.code)") }
    }
}

private struct Face: Hashable, Sendable {
    var id: PersonID
    var name: String
    var avatar: PlayerAvatar
    var isMuted: Bool

    @MainActor init(_ person: Person) {
        id = person.id
        name = person.displayName
        avatar = PlayerAvatar(of: person)
        isMuted = person.isMuted
    }
}
