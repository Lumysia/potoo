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
                    Button("Set Up Online Identity", action: setUp)
                        .buttonStyle(.borderedProminent)
                        .controllerFocus(isDefault: true, shape: .capsule, action: setUp)
                }
                .navigationTitle("Friends")
                .meButton()
                .controllerFocusGroup()
            }
        }
    }

    private func setUp() {
        app.identity.begin(resuming: .section(.friends))
    }
}

private struct FriendsView: View {
    @State private var model: FriendsModel
    @State private var isAddingGroup = false
    @State private var groupInfo: GroupInfoTarget?
    @State private var controllerRow: FriendsDestination?
    @Environment(\.showChoices) private var showChoices
    @Environment(AppModel.self) private var app
    @Environment(PlayersModel.self) private var players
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
        return ScrollViewReader { reader in
            List(selection: $app.friendsDestination) {
                chats.listSectionSeparator(.hidden)
            }
            .environment(\.showsInputFocus, ControllerInput.shared.isControllerInUse)
            .controllerCommands(handle)
            .onChange(of: controllerRow) { _, row in
                if let row { withAnimation { reader.scrollTo(row) } }
            }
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
                .controllerCommands { command in
                    guard command == .back, sizeClass == .compact, app.friendsDestination != nil else { return false }
                    app.friendsDestination = nil
                    return true
                }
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
            .sheet(item: $groupInfo) { target in
                GroupInfoView(id: target.id, friends: model, pictures: players.pictures)
                    .sheetSize()
            }
            .failureAlert(model.failure, covered: app.isAddingFriend || isAddingGroup || groupInfo != nil) { model.failure = nil }
    }

    @ViewBuilder
    private var chats: some View {
        if model.isOffline {
            Section {
                Label {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("This Device Is Offline")
                            .font(.headline)
                        Text("Friends, chats and rooms come back when it’s online again.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                } icon: {
                    Image(systemName: "wifi.slash")
                        .foregroundStyle(Theme.warning)
                }
                .accessibilityElement(children: .combine)
            }
        }
        if model.showsSavedMessages(titled: ChatTitle.saved.text) {
            Section {
                SavedMessagesRow(chat: model.savedMessages)
                    .listRow(.chat(.own), controllerRow: controllerRow)
                    .chatRowActions(.own, title: ChatTitle.saved.text, model: model, showInfo: {}, ended: { _ in })
            }
        }
        if !model.requests.isEmpty {
            Section {
                Label("Friend Requests", systemImage: "person.crop.circle.badge.questionmark")
                    .badge(model.requests.count)
                    .listRow(.requests, controllerRow: controllerRow)
            }
        }
        if !model.blocked.isEmpty {
            Section {
                Label("Blocked People", systemImage: "hand.raised")
                    .badge(model.blocked.count)
                    .listRow(.blocked, controllerRow: controllerRow)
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
                    ChatRow(chat: chat)
                        .listRow(.chat(chat.id), controllerRow: controllerRow)
                        .chatRowActions(chat.id, title: chat.title.text, model: model, showInfo: { showInfo(chat.id) }, ended: { ended($0, chat.id) })
                }
            }
        }
        ForEach(model.sections) { section in
            Section(section.status.title) {
                ForEach(section.rows) { row in
                    FriendRowView(row: row)
                        .listRow(.chat(row.scope), controllerRow: controllerRow)
                        .chatRowActions(row.scope, title: row.person.displayName, model: model, showInfo: { showInfo(row.scope) }, ended: { ended($0, row.scope) })
                }
            }
        }
    }

    /// The rows a controller moves through, in the list's order.
    private var rows: [FriendsDestination] {
        var rows: [FriendsDestination] = []
        if model.showsSavedMessages(titled: ChatTitle.saved.text) { rows.append(.chat(.own)) }
        if !model.requests.isEmpty { rows.append(.requests) }
        if !model.blocked.isEmpty { rows.append(.blocked) }
        rows += model.otherChats.map { .chat($0.id) }
        rows += model.sections.flatMap(\.rows).map { .chat($0.scope) }
        return rows
    }

    /// A controller moves its own highlight through the list and A opens the row, since on an
    /// iPhone the list's selection is the open chat.
    private func handle(_ command: InputCommand) -> Bool {
        switch command {
        case .move(let direction):
            guard direction == .up || direction == .down else { return false }
            let moved = GridSelection.moved(from: controllerRow ?? app.friendsDestination, direction, columns: 1, sections: [rows])
            guard moved != controllerRow else { return false }
            controllerRow = moved
            return true
        case .activate:
            guard let row = controllerRow, rows.contains(row) else { return false }
            app.friendsDestination = row
            return true
        case .menu:
            guard case .chat(let scope) = controllerRow, let title = title(of: scope) else { return false }
            let runner = ChatActionRunner(scope: scope, model: model, showInfo: { showInfo(scope) }, ended: { ended($0, scope) })
            let panel = runner.panel(title: title, show: showChoices)
            guard !panel.choices.isEmpty else { return false }
            showChoices(panel)
            return true
        default:
            return false
        }
    }

    private func title(of scope: Scope) -> String? {
        if scope == .own { return ChatTitle.saved.text }
        if let chat = model.otherChats.first(where: { $0.id == scope }) { return chat.title.text }
        return model.sections.flatMap(\.rows).first { $0.scope == scope }?.person.displayName
    }

    private func showInfo(_ scope: Scope) {
        switch scope {
        case .own: break
        case .pair(let person): app.open(.friend(PotooInterface.PersonID(person.description)))
        case .group(let group): groupInfo = GroupInfoTarget(id: group)
        }
    }

    private func ended(_ action: ChatAction, _ scope: Scope) {
        app.chatEnded(scope, by: action, in: model)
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
    /// A row of the list of chats, tagged with what it opens and ringed while a controller is on it.
    func listRow(_ destination: FriendsDestination, controllerRow: FriendsDestination?) -> some View {
        inputFocus(controllerRow == destination, .ring(.rounded(10)))
            .id(destination)
            .tag(destination)
    }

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
        case .favorites: "Favorites"
        case .playing: "Playing"
        case .online: "Online"
        case .offline: "Offline"
        }
    }
}

private struct GroupInfoTarget: Identifiable {
    let id: BurrowCore.GroupID
}

/// A chat that isn't with a friend: a group, or someone who is no longer one.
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
                Text("\(group.members.count) members")
            }
        }
    }
}

private struct FriendRowView: View {
    let row: FriendRow
    @Environment(AppModel.self) private var app

    var body: some View {
        FriendRowContent(row: row) {
            if row.canJoin, let room = row.room {
                AsyncButton("Join") { app.play.failure = await app.play.join(room.pass) }
                    .buttonStyle(.bordered)
                    .buttonBorderShape(.capsule)
            }
        }
    }
}

/// A friend in a list: their picture, which opens their page, their name, and what they play,
/// their last message or how lately they were around.
struct FriendRowContent<Accessory: View>: View {
    let row: FriendRow
    @ViewBuilder var accessory: Accessory

    private var profile: PotooInterface.PersonID { PotooInterface.PersonID(row.person.id.description) }

    var body: some View {
        ChatListRow(title: row.person.displayName, chat: row.chat) {
            ProfileButton(person: profile) {
                PersonAvatarView(person: row.person, size: 44, showsPresence: true)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("\(row.person.displayName), Profile"))
        } subtitle: {
            VStack(alignment: .leading, spacing: 2) {
                if let game = row.playing?.gameName {
                    Label("Playing \(game)", systemImage: "gamecontroller.fill")
                        .foregroundStyle(Theme.playing)
                        .lineLimit(1)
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
        .navigationTitle("Blocked People")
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
