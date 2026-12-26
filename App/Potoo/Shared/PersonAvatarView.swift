import BurrowCore
import PotooAppModel
import PotooBurrow
import PotooInterface
import SwiftUI

struct PersonAvatarView: View {
    let person: Person
    var size: CGFloat = 40
    var showsPresence = false

    var body: some View {
        PlayerAvatarView(avatar: PlayerAvatar(of: person), size: size)
            .clipShape(.circle)
            .pictureOrigin(size: size)
            .overlay(alignment: .bottomTrailing) {
                if showsPresence, person.presence.isOnline {
                    Circle()
                        .fill(Theme.online)
                        .frame(width: size * 0.3, height: size * 0.3)
                        .overlay(Circle().stroke(.background, lineWidth: max(1.5, size * 0.05)))
                        .offset(x: size * 0.02, y: size * 0.02)
                }
            }
    }
}

struct ChatAvatarView: View {
    let scope: Scope
    var size: CGFloat = 44
    var showsPresence = false
    @Environment(AppModel.self) private var app

    private var directory: FriendDirectory? { app.identity.burrow?.friends.directory }

    var body: some View {
        switch scope {
        case .own:
            SavedMessagesAvatar(size: size)
        case .pair(let id):
            if let person = directory?.person(id) {
                PersonAvatarView(person: person, size: size, showsPresence: showsPresence)
            } else {
                PlayerAvatarView(avatar: .derived(of: id), size: size)
                    .pictureOrigin(size: size)
            }
        case .group(let id):
            GroupAvatarView(group: id, photo: directory?.groups[id]?.avatar, size: size)
        }
    }
}

struct GroupAvatarView: View {
    let group: GroupID
    let photo: FileRef?
    var size: CGFloat = 44

    var body: some View {
        PlayerAvatarView(avatar: PlayerAvatar(of: group, photo: photo), size: size)
            .pictureOrigin(size: size)
    }
}

struct PersonIconView: View {
    let person: PersonRef
    var size: CGFloat = 28
    @Environment(AppModel.self) private var app
    @Environment(PlayersModel.self) private var players: PlayersModel?

    var body: some View {
        if let known = Self.known(person, in: app) {
            PersonAvatarView(person: known, size: size)
        } else if Self.isMe(person, in: app), let mine = players?.active {
            PlayerAvatarView(avatar: mine.avatar, size: size)
        } else {
            Image(systemName: "person.crop.circle")
                .font(.system(size: size))
                .foregroundStyle(.secondary)
        }
    }

    static func known(_ person: PersonRef, in app: AppModel) -> Person? {
        guard let id = PersonID(person) else { return nil }
        return app.identity.burrow?.friends.directory.person(id)
    }

    static func isMe(_ person: PersonRef, in app: AppModel) -> Bool {
        app.identity.burrow?.identity.me.description == person.rawValue
    }

    static func isKnown(_ person: PersonRef, in app: AppModel) -> Bool {
        known(person, in: app) != nil
    }
}
