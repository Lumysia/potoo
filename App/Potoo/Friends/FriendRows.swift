import BurrowCore
import PotooAppModel
import PotooBurrow
import PotooInterface
import SwiftUI

extension FriendSection.Status {
    var title: LocalizedStringKey {
        switch self {
        case .favorites: "Favorites"
        case .playing: "Playing"
        case .online: "Online"
        case .offline: "Offline"
        }
    }
}

struct ChatRow: View {
    let chat: ChatListItem
    @Environment(AppModel.self) private var app

    var body: some View {
        ChatListRow(title: chat.title.text, chat: chat) {
            ChatAvatarView(scope: chat.id)
        } subtitle: {
            if chat.last != nil {
                ChatPreview(chat: chat)
            } else if case .group(let id) = chat.id, let group = app.identity.burrow?.friends.directory.groups[id] {
                if group.isOutdated {
                    Text("Can’t Be Used Anymore")
                } else {
                    Text("\(group.members.count) members")
                }
            }
        }
    }
}

struct FriendRowView: View {
    let row: FriendRow
    @Environment(AppModel.self) private var app

    var body: some View {
        FriendRowContent(row: row) {
            if row.canJoin, let room = row.room {
                AsyncButton("Join") { app.play.failure = await app.play.join(room.pass) }
                    .secondaryButton()
                    .buttonBorderShape(.capsule)
            }
        }
    }
}

struct FriendRowContent<Accessory: View>: View {
    let row: FriendRow
    @ViewBuilder var accessory: Accessory

    private var profile: PersonRef { PersonRef(row.person.id) }

    var body: some View {
        ChatListRow(title: row.person.displayName, chat: row.chat) {
            ProfileButton(person: profile) {
                PersonAvatarView(person: row.person, size: 44, showsPresence: true)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("\(row.person.displayName), Profile"))
        } subtitle: {
            VStack(alignment: .leading, spacing: 2) {
                if let playing = row.playing {
                    PlayingLine(playing: playing)
                }
                if let chat = row.chat, chat.last != nil {
                    ChatPreview(chat: chat)
                        .lineLimit(row.playing == nil ? 2 : 1)
                } else if row.playing == nil {
                    PresenceText(presence: row.person.presence)
                }
            }
        } accessory: {
            accessory
        }
    }
}

struct PlayingLine: View {
    let playing: PlayingStatus

    var body: some View {
        Label {
            Text("Playing \(playing.gameName)")
        } icon: {
            GameBadge(title: playing.title, size: 16)
        }
        .foregroundStyle(Theme.playing)
        .lineLimit(1)
    }
}

struct PresenceText: View {
    let presence: Presence

    var body: some View {
        switch presence {
        case .online:
            Text("Online")
        case .offline(let lastSeen?):
            Text("Last seen \(lastSeen, format: .relative(presentation: .named, unitsStyle: .wide))")
        case .offline(nil):
            Text("Offline")
        }
    }
}

struct SentRequestRow: View {
    let person: Person
    let lastTried: Date?
    let isUndelivered: Bool
    let isOffline: Bool

    var body: some View {
        HStack(spacing: 12) {
            PersonAvatarView(person: person, size: 40)
            VStack(alignment: .leading, spacing: 2) {
                Text(person.displayName)
                    .font(.headline)
                state
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                if let lastTried {
                    Text("Last tried at \(lastTried.formatted(date: .omitted, time: .standard))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var state: Text {
        if !isUndelivered {
            Text("Received, waiting for an answer")
        } else if isOffline {
            Text("Sends when you’re back online")
        } else {
            Text("Not received yet. Potoo keeps trying, and it arrives when you’re both online.")
        }
    }
}
