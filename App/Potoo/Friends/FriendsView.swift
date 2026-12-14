import PotooAppModel
import PotooInterface
import SwiftUI
import BurrowCore

struct FriendsSection: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        if let burrow = app.identity.burrow {
            FriendsView(model: app.friends(on: burrow))
        } else {
            NavigationStack {
                ContentUnavailableView {
                    Label("No Friends Yet", systemImage: "person.2")
                } description: {
                    Text("Friends, chats and rooms need an online identity.")
                } actions: {
                    Button("Set Up Online Identity") { app.identity.begin(resuming: .section(.friends)) }
                        .buttonStyle(.borderedProminent)
                }
                .navigationTitle("Friends")
            }
        }
    }
}

private struct FriendsView: View {
    @State private var model: FriendsModel
    @State private var selection: Scope?
    @State private var isAddingFriend = false

    init(model: FriendsModel) {
        _model = State(initialValue: model)
    }

    var body: some View {
        NavigationSplitView {
            List(selection: $selection) {
                if model.isOffline {
                    Section {
                        Label {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("This Device Is Offline")
                                    .font(.headline)
                                Text("Friends, chats and rooms come back when it's online again.")
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                            }
                        } icon: {
                            Image(systemName: "wifi.slash")
                                .foregroundStyle(.orange)
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
                if !model.requests.isEmpty {
                    Section {
                        NavigationLink {
                            RequestsView(model: model)
                        } label: {
                            Label("Friend Requests", systemImage: "person.crop.circle.badge.questionmark")
                                .badge(model.requests.count)
                        }
                    }
                }
                if !model.sentRequests.isEmpty {
                    Section("Sent Requests") {
                        ForEach(model.sentRequests) { person in
                            SentRequestRow(person: person, lastTried: model.lastTried(person))
                        }
                    }
                }
                if !model.chats.isEmpty {
                    Section("Chats") {
                        ForEach(model.chats) { chat in
                            ChatRow(chat: chat).tag(chat.id)
                        }
                    }
                }
                Section("Friends") {
                    ForEach(model.friends) { person in
                        FriendRow(person: person, model: model).tag(Scope.pair(person.id))
                    }
                }
            }
            .navigationTitle("Friends")
            .searchable(text: $model.searchText)
            .toolbar {
                ToolbarItem {
                    Button {
                        isAddingFriend = true
                    } label: {
                        Label("Add Friend", systemImage: "person.badge.plus")
                    }
                }
            }
            .overlay {
                if model.friends.isEmpty, model.chats.isEmpty, !model.searchText.isEmpty {
                    ContentUnavailableView.search(text: model.searchText)
                }
            }
        } detail: {
            if let selection {
                ConversationScreen(friends: model, scope: selection)
                    .id(selection)
            } else {
                ContentUnavailableView("No Chat Selected", systemImage: "bubble.left.and.bubble.right")
            }
        }
        .task { await model.follow() }
        .sheet(isPresented: $isAddingFriend) { AddFriendView(model: model).sheetSize() }
        .failureAlert(model.failure, covered: isAddingFriend) { model.failure = nil }
    }
}

private struct ChatRow: View {
    let chat: ChatListItem

    var body: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 2) {
                Text(chat.title.text)
                    .font(.headline)
                if let last = chat.last {
                    Text(last.preview)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 4) {
                if let last = chat.last {
                    Text(last.sentAt, format: .relative(presentation: .numeric, unitsStyle: .narrow))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                if chat.unread > 0 {
                    Text(chat.unread, format: .number)
                        .font(.caption.bold())
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(.tint, in: .capsule)
                        .foregroundStyle(.white)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }
}

private struct FriendRow: View {
    let person: Person
    let model: FriendsModel
    @Environment(AppModel.self) private var app

    var body: some View {
        HStack {
            Image(systemName: "circle.fill")
                .font(.system(size: 8))
                .foregroundStyle(person.presence.isOnline ? .green : .secondary.opacity(0.4))
                .accessibilityLabel(person.presence.isOnline ? Text("Online") : Text("Offline"))
            VStack(alignment: .leading, spacing: 2) {
                Text(person.displayName)
                    .font(.headline)
                if let game = model.playing(person) {
                    Text("Playing \(game)")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer()
            if let room = model.room(of: person), room.players < room.capacity {
                AsyncButton("Join") { app.play.failure = await app.play.join(room.pass) }
                    .buttonStyle(.bordered)
            }
        }
    }
}

private struct SentRequestRow: View {
    let person: Person
    let lastTried: Date?

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(person.displayName)
                .font(.headline)
            Text("Request sent, waiting")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            if let lastTried {
                Text("Last tried at \(lastTried.formatted(date: .omitted, time: .standard))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

private struct RequestsView: View {
    let model: FriendsModel

    var body: some View {
        List(model.requests) { person in
            HStack {
                Text(person.displayName)
                Spacer()
                AsyncButton("Decline") { await model.decline(person) }
                    .buttonStyle(.bordered)
                AsyncButton("Accept") { await model.accept(person) }
                    .buttonStyle(.borderedProminent)
            }
            .busyScope()
        }
        .navigationTitle("Friend Requests")
    }
}

extension ChatTitle {
    var text: String {
        switch self {
        case .saved: String(localized: "Notes to Self")
        case .person(let name): name.text
        case .group(let name), .leftGroup(let name): name
        case .unknownGroup: String(localized: "Group")
        }
    }
}

extension Message {
    var preview: String {
        switch content {
        case .text(let text): text
        case .retracted: String(localized: "Message withdrawn")
        case .app(let payload):
            payload.kind.rawValue == RoomInvite.descriptor.name ? String(localized: "Invitation to play") : String(localized: "Something this version of Potoo can’t show")
        }
    }
}
