import BurrowCore
import PotooAppModel
import PotooInterface
import SwiftUI

/// A person's picture, the one their profile carries or the animal drawn from their key, with a
/// green dot at its corner while they are online.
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

/// The picture of a chat: the person's own, the player's with a bookmark for Saved Messages, or
/// the group's photo or colour.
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

/// A group's picture: the photo its admins chose, or two people on a colour of the group's own.
struct GroupAvatarView: View {
    let group: BurrowCore.GroupID
    let photo: FileRef?
    var size: CGFloat = 44

    var body: some View {
        PlayerAvatarView(avatar: PlayerAvatar(of: group, photo: photo), size: size)
            .pictureOrigin(size: size)
    }
}

/// The small picture beside a person in a room: their own when the directory knows them, a
/// plain symbol for a stranger.
struct PersonIconView: View {
    let person: PotooInterface.PersonID
    var size: CGFloat = 28
    @Environment(AppModel.self) private var app

    var body: some View {
        if let known = Self.known(person, in: app) {
            PersonAvatarView(person: known, size: size)
        } else {
            Image(systemName: "person.crop.circle")
                .font(.system(size: size))
                .foregroundStyle(.secondary)
        }
    }

    static func known(_ person: PotooInterface.PersonID, in app: AppModel) -> Person? {
        guard let id = BurrowCore.PersonID(person.rawValue) else { return nil }
        return app.identity.burrow?.friends.directory.person(id)
    }

    static func isMe(_ person: PotooInterface.PersonID, in app: AppModel) -> Bool {
        app.identity.burrow?.identity.me.description == person.rawValue
    }

    static func isKnown(_ person: PotooInterface.PersonID, in app: AppModel) -> Bool {
        known(person, in: app) != nil
    }
}
