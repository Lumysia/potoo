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
                .meButton()
            }
        }
    }
}

private struct FriendsView: View {
    @State private var model: FriendsModel
    @State private var isAddingFriend = false
    @State private var isAddingGroup = false
    @Environment(AppModel.self) private var app
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.sheetOrigins) private var origins

    init(model: FriendsModel) {
        _model = State(initialValue: model)
    }

    var body: some View {
        @Bindable var app = app
        NavigationSplitView {
            List(selection: $app.chat) {
                chats.listSectionSeparator(.hidden)
            }
            .chatListStyle(isCompact: sizeClass == .compact)
            .navigationTitle("Friends")
            #if os(iOS)
            .toolbar { actions }
            .meButton(sizeClass == .compact)
            #endif
            .overlay {
                if !model.hasAnyone, !model.searchText.isEmpty {
                    ContentUnavailableView.search(text: model.searchText)
                } else if !model.hasAnyone, model.requests.isEmpty, model.sentRequests.isEmpty {
                    ContentUnavailableView {
                        Label("No Friends Yet", systemImage: "person.2")
                    } description: {
                        Text("Add a friend with their friend code to chat and play together.")
                    } actions: {
                        Button("Add Friend") { isAddingFriend = true }
                            .buttonStyle(.borderedProminent)
                    }
                }
            }
            #if os(macOS)
            .navigationSplitViewColumnWidth(min: 260, ideal: 300, max: 400)
            #endif
        } detail: {
            Group {
                if let selection = app.chat {
                    ConversationScreen(friends: model, scope: selection)
                        .id(selection)
                } else {
                    ContentUnavailableView("No Chat Selected", systemImage: "bubble.left.and.bubble.right")
                }
            }
            #if os(iOS)
            .meButton(sizeClass != .compact)
            #endif
        }
        .searchable(text: $model.searchText, placement: .sidebar)
        #if os(macOS)
        .meButton()
        .toolbar { actions }
        #endif
        .task { await model.follow() }
        .sheet(isPresented: $isAddingFriend) {
            AddFriendView(model: model)
                .sheetSize()
                .growsFrom(.addFriend, in: origins)
        }
        .sheet(isPresented: $isAddingGroup) {
            NewGroupView(model: model) { app.chat = $0 }
                .sheetSize()
                .growsFrom(.newGroup, in: origins)
        }
        .failureAlert(model.failure, covered: isAddingFriend || isAddingGroup) { model.failure = nil }
    }

    @ViewBuilder
    private var chats: some View {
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
        if model.showsSavedMessages(titled: ChatTitle.saved.text) {
            Section {
                SavedMessagesRow(chat: model.savedMessages).tag(Scope.own)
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
        if !model.blocked.isEmpty {
            Section {
                NavigationLink {
                    BlockedView(model: model)
                } label: {
                    Label("Blocked", systemImage: "hand.raised")
                        .badge(model.blocked.count)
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
        if !model.otherChats.isEmpty {
            Section("Chats") {
                ForEach(model.otherChats) { chat in
                    ChatRow(chat: chat, person: model.person(in: chat.id)).tag(chat.id)
                }
            }
        }
        ForEach(model.sections) { section in
            Section(section.status.title) {
                ForEach(section.rows) { row in
                    FriendRowView(row: row).tag(row.scope)
                }
            }
        }
    }

    /// New Group and Add Friend. On the Mac they sit in the window's toolbar with the player's
    /// picture, since the strip above the sidebar has no room for them; on iPhone and iPad they
    /// are in the list's own bar, and the picture moves to the chat's side once both show.
    @ToolbarContentBuilder
    private var actions: some ToolbarContent {
        ToolbarItem {
            Button {
                isAddingGroup = true
            } label: {
                Label("New Group", systemImage: "person.3")
            }
            .disabled(model.groupCandidates.isEmpty)
        }
        .sheetOrigin(.newGroup, in: origins)
        ToolbarItem {
            Button {
                isAddingFriend = true
            } label: {
                Label("Add Friend", systemImage: "person.badge.plus")
            }
        }
        .sheetOrigin(.addFriend, in: origins)
    }
}

private extension View {
    /// A plain list of chats when it fills an iPhone-width screen, as Messages has it, and the
    /// sidebar's own style beside an open chat.
    @ViewBuilder
    func chatListStyle(isCompact: Bool) -> some View {
        #if os(iOS)
        if isCompact { listStyle(.plain) } else { listStyle(.sidebar) }
        #else
        self
        #endif
    }
}

extension FriendSection.Status {
    var title: LocalizedStringKey {
        switch self {
        case .playing: "Playing"
        case .online: "Online"
        case .offline: "Offline"
        }
    }
}

struct RowTrailing: View {
    let chat: ChatListItem?

    var body: some View {
        VStack(alignment: .trailing, spacing: 4) {
            if let last = chat?.last {
                Text(verbatim: ChatDates.brief(for: last.sentAt))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            if let chat {
                if chat.unread > 0 {
                    Text(chat.unread, format: .number)
                        .font(.caption.bold())
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(chat.isMuted ? AnyShapeStyle(.secondary) : AnyShapeStyle(.tint), in: .capsule)
                        .foregroundStyle(.white)
                } else if chat.isMuted {
                    Image(systemName: "bell.slash.fill")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .accessibilityLabel(Text("Muted"))
                }
            }
        }
    }
}

private struct ChatRow: View {
    let chat: ChatListItem
    let person: Person?

    var body: some View {
        HStack(spacing: 12) {
            ChatAvatarView(title: chat.title, person: person)
            VStack(alignment: .leading, spacing: 2) {
                Text(chat.title.text)
                    .font(.headline)
                if let last = chat.last {
                    Text(Self.preview(of: chat, last))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
            }
            Spacer()
            RowTrailing(chat: chat)
        }
        .accessibilityElement(children: .combine)
    }

    private static func preview(of chat: ChatListItem, _ last: Message) -> String {
        if case .friend(let name) = chat.lastSender { "\(name): \(last.preview)" } else { last.preview }
    }
}

private struct FriendRowView: View {
    let row: FriendRow
    @Environment(AppModel.self) private var app

    private var profile: AppRoute { .friend(PotooInterface.PersonID(row.person.id.description)) }

    var body: some View {
        HStack(spacing: 12) {
            Button {
                app.open(profile)
            } label: {
                PersonAvatarView(person: row.person, size: 44, showsPresence: true)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("\(row.person.displayName), Profile"))
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: row.person.displayName)
                    .font(.headline)
                if let game = row.person.playingGame {
                    Label("Playing \(game)", systemImage: "gamecontroller.fill")
                        .font(.subheadline)
                        .foregroundStyle(.green)
                }
                if let last = row.chat?.last {
                    Text(last.preview)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(row.person.playingGame == nil ? 2 : 1)
                } else if row.person.playingGame == nil {
                    PresenceText(presence: row.person.presence)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer()
            if row.canJoin, let room = row.room {
                AsyncButton("Join") { app.play.failure = await app.play.join(room.pass) }
                    .buttonStyle(.bordered)
            }
            RowTrailing(chat: row.chat)
        }
        .rowActions {
            Button("Profile", systemImage: "person.crop.circle") { app.open(profile) }
        }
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

private struct SentRequestRow: View {
    let person: Person
    let lastTried: Date?

    var body: some View {
        HStack(spacing: 12) {
            PersonAvatarView(person: person, size: 40)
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
        }
        .accessibilityElement(children: .combine)
    }
}

private struct BlockedView: View {
    let model: FriendsModel
    @Environment(AppModel.self) private var app

    var body: some View {
        List(model.blocked) { person in
            Button {
                app.open(.friend(PotooInterface.PersonID(person.id.description)))
            } label: {
                HStack(spacing: 12) {
                    PersonAvatarView(person: person, size: 40)
                    Text(person.displayName)
                        .foregroundStyle(.primary)
                }
            }
            .buttonStyle(.plain)
        }
        .navigationTitle("Blocked")
        .overlay {
            if model.blocked.isEmpty {
                ContentUnavailableView("No Blocked People", systemImage: "hand.raised")
            }
        }
    }
}

private struct RequestsView: View {
    let model: FriendsModel

    var body: some View {
        List(model.requests) { person in
            HStack(spacing: 12) {
                PersonAvatarView(person: person, size: 40)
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
        case .saved: String(localized: "Saved Messages")
        case .person(let name): name.text
        case .group(let name), .leftGroup(let name): name
        case .unknownGroup: String(localized: "Group")
        }
    }
}

extension Message {
    var text: String? {
        if case .text(let text) = content { text } else { nil }
    }

    var preview: String {
        switch content {
        case .text(let text): text.isEmpty ? attachmentSummary : text
        case .retracted: String(localized: "Message withdrawn")
        case .app(let payload):
            payload.kind.rawValue == RoomInvite.descriptor.name ? String(localized: "Invitation to play") : String(localized: "Something this version of Potoo can’t show")
        }
    }

    private var attachmentSummary: String {
        guard let first = attachments.first else { return "" }
        if attachments.count > 1 { return String(localized: "\(attachments.count) attachments") }
        switch MediaKind(mediaType: first.mediaType) {
        case .image: return String(localized: "Photo")
        case .video: return String(localized: "Video")
        case .other: return String(localized: "File")
        }
    }
}
