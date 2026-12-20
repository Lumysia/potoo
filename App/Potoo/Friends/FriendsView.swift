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
    @State private var isAddingGroup = false
    @Environment(AppModel.self) private var app
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.sheetOrigins) private var origins

    #if os(macOS)
    @State private var showsChats = true
    #else
    @State private var isReturningToChats = false
    #endif

    init(model: FriendsModel) {
        _model = State(initialValue: model)
    }

    private var hasDirectoryRows: Bool {
        !model.requests.isEmpty || !model.sentRequests.isEmpty || !model.blocked.isEmpty
    }

    private var chatList: some View {
        @Bindable var app = app
        return List(selection: $app.friendsDestination) {
            chats.listSectionSeparator(.hidden)
        }
        .chatListStyle(isCompact: sizeClass == .compact)
        .navigationTitle("Friends")
        #if os(iOS)
        .toolbar { actions }
        .meButton(sizeClass == .compact)
        #endif
        .overlay {
            if !model.hasAnyone, !hasDirectoryRows, !model.searchText.isEmpty, !model.showsSavedMessages(titled: ChatTitle.saved.text) {
                ContentUnavailableView.search(text: model.searchText)
            } else if !model.hasAnyone, !hasDirectoryRows, model.searchText.isEmpty {
                ContentUnavailableView {
                    Label("No Friends Yet", systemImage: "person.2")
                } description: {
                    Text("Add a friend with their friend code to chat and play together.")
                } actions: {
                    Button("Add Friend") { app.isAddingFriend = true }
                        .buttonStyle(.borderedProminent)
                }
            }
        }
    }

    @ViewBuilder
    private var detail: some View {
        switch app.friendsDestination {
        case .chat(let scope):
            ConversationScreen(friends: model, scope: scope)
                .id(scope)
        case .requests:
            RequestsView(model: model)
        case .blocked:
            BlockedView(model: model)
        case nil:
            ContentUnavailableView("No Chat Selected", systemImage: "bubble.left.and.bubble.right")
        }
    }

    private var columns: some View {
        #if os(macOS)
        HSplitView {
            if showsChats {
                chatList
                    .listStyle(.sidebar)
                    .sectionSearch(text: $model.searchText)
                    .frame(minWidth: 260, idealWidth: 300, maxWidth: 340)
            }
            detail.frame(minWidth: 320, idealWidth: 650, maxWidth: .infinity, maxHeight: .infinity)
        }
        .toolbarWithMeButton {
            ToolbarItem(placement: .navigation) {
                Button("Toggle Sidebar", systemImage: "sidebar.left") { showsChats.toggle() }
                    .keyboardShortcut("s", modifiers: [.control, .command])
            }
            actions
        }
        #else
        NavigationSplitView {
            chatList
                .toolbar(tabBar, for: .tabBar)
                .onAppear { isReturningToChats = fillsScreenWithChat }
                .onDisappear { isReturningToChats = false }
        } detail: {
            detail
                .meButton(sizeClass != .compact)
                .toolbar(tabBar, for: .tabBar)
        }
        .searchable(text: $model.searchText, placement: .sidebar)
        .onChange(of: app.friendsDestination) { isReturningToChats = false }
        #endif
    }

    #if os(iOS)
    private var fillsScreenWithChat: Bool {
        guard sizeClass == .compact, case .chat = app.friendsDestination else { return false }
        return true
    }

    /// Hidden while a chat fills the screen, its message field where the bar would be, and back
    /// as the list of chats starts to return. Both columns say the same, since a bar hidden by
    /// the chat alone comes back only once the chat has left.
    private var tabBar: Visibility {
        fillsScreenWithChat && !isReturningToChats ? .hidden : .visible
    }
    #endif

    var body: some View {
        @Bindable var app = app
        columns
            .task { await model.follow() }
            .sheet(isPresented: $app.isAddingFriend) {
                AddFriendView(model: model)
                    .sheetSize()
                    .growsFrom(.addFriend, in: origins)
            }
            .sheet(isPresented: $isAddingGroup) {
                NewGroupView(model: model) { app.friendsDestination = .chat($0) }
                    .sheetSize()
                    .growsFrom(.newGroup, in: origins)
            }
            .failureAlert(model.failure, covered: app.isAddingFriend || isAddingGroup) { model.failure = nil }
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
                SavedMessagesRow(chat: model.savedMessages).tag(FriendsDestination.chat(.own))
            }
        }
        if !model.requests.isEmpty {
            Section {
                Label("Friend Requests", systemImage: "person.crop.circle.badge.questionmark")
                    .badge(model.requests.count)
                    .tag(FriendsDestination.requests)
            }
        }
        if !model.blocked.isEmpty {
            Section {
                Label("Blocked", systemImage: "hand.raised")
                    .badge(model.blocked.count)
                    .tag(FriendsDestination.blocked)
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
                    ChatRow(chat: chat, person: model.person(in: chat.id)).tag(FriendsDestination.chat(chat.id))
                }
            }
        }
        ForEach(model.sections) { section in
            Section(section.status.title) {
                ForEach(section.rows) { row in
                    FriendRowView(row: row).tag(FriendsDestination.chat(row.scope))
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
                app.isAddingFriend = true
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

struct ChatRow: View {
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

    private var profile: PotooInterface.PersonID { PotooInterface.PersonID(row.person.id.description) }

    var body: some View {
        HStack(spacing: 12) {
            ProfileButton(person: profile) {
                PersonAvatarView(person: row.person, size: 44, showsPresence: true)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("\(row.person.displayName), Profile"))
            FriendSummary(row: row)
            Spacer()
            if row.canJoin, let room = row.room {
                AsyncButton("Join") { app.play.failure = await app.play.join(room.pass) }
                    .buttonStyle(.bordered)
            }
            RowTrailing(chat: row.chat)
        }
        .rowActions {
            Button("Profile", systemImage: "person.crop.circle") { app.open(.friend(profile)) }
        }
    }
}

/// A friend in a list: their name, what they play, and their last message or how lately they
/// were around.
struct FriendSummary: View {
    let row: FriendRow

    var body: some View {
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

    var body: some View {
        List(model.blocked) { person in
            ProfileButton(person: PotooInterface.PersonID(person.id.description)) {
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
        .overlay {
            if model.requests.isEmpty {
                ContentUnavailableView("No Friend Requests", systemImage: "person.crop.circle.badge.checkmark")
            }
        }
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

    var isTraffic: Bool {
        if case .app(let payload) = content { DataKinds.isTraffic(named: payload.kind.rawValue) } else { false }
    }

    var preview: String {
        switch content {
        case .text(let text): text.isEmpty ? attachmentSummary : text
        case .retracted: String(localized: "Message withdrawn")
        case .app(let payload):
            switch payload.kind.rawValue {
            case RoomInvite.descriptor.name: String(localized: "Invitation to play")
            case WorkshopEntry.descriptor.name: String(localized: "Mod")
            default: String(localized: "Something this version of Potoo can’t show")
            }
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
