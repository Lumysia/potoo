import BurrowCore
import PotooAppModel
import PotooBurrow
import PotooInterface
import SwiftUI

struct FriendsSection: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        if let burrow = app.identity.burrow {
            FriendsView(model: app.friends(on: burrow))
        } else if !app.identity.isSettled {
            NavigationStack {
                IdentityOpening(identity: app.identity)
                    .navigationTitle("Friends")
                    .tabRootTitle()
                    .meButton()
                    .controllerFocusGroup()
            }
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
                .tabRootTitle()
                .meButton()
                .controllerFocusGroup()
            }
        }
    }

    private func setUp() {
        app.identity.begin(resuming: .section(.friends))
    }
}

private enum FriendsRow: Hashable {
    case page(FriendsDestination)
    case message(MessageID)
}

private struct FriendsView: View {
    @State private var model: FriendsModel
    @State private var isAddingGroup = false
    @State private var groupInfo: GroupInfoTarget?
    @State private var controllerRow: FriendsRow?
    @State private var menuRunner: ChatActionRunner?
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
            .headerProminence(.increased)
            .environment(\.showsInputFocus, ControllerInput.shared.isControllerInUse)
            .controllerCommands(handle)
            .onChange(of: controllerRow) { _, row in
                if let row { withAnimation { reader.scrollTo(row) } }
            }
        }
        .chatListStyle(isCompact: sizeClass == .compact)
        .navigationTitle("Friends")
        .tabRootTitle()
        #if os(iOS)
        .toolbar { actions }
        .meButton(sizeClass == .compact)
        #endif
        .overlay {
            if !model.hasAnyone, !hasDirectoryRows, model.messages.found.isEmpty, model.messages.query == SearchQuery(model.searchText), !model.searchText.isEmpty, !model.showsSavedMessages(titled: ChatTitle.saved.text) {
                ContentUnavailableView.search(text: model.searchText)
            } else if !model.hasAnyone, !hasDirectoryRows, model.searchText.isEmpty {
                ContentUnavailableView {
                    Label("No Friends Yet", systemImage: "person.2")
                } description: {
                    Text("Add a friend with their friend code to chat and play together.")
                } actions: {
                    Button("Add Friend", action: addFriend)
                        .buttonStyle(.borderedProminent)
                        .controllerFocus(isDefault: true, shape: .capsule, action: addFriend)
                }
                .controllerFocusGroup()
            }
        }
    }

    private var detail: some View {
        destination.inControllerPane()
    }

    @ViewBuilder
    private var destination: some View {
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
                    .sidebarSearch(text: $model.searchText)
                    .frame(minWidth: 260, idealWidth: 300, maxWidth: 340)
            }
            detail.frame(minWidth: 320, idealWidth: 650, maxWidth: .infinity, maxHeight: .infinity)
        }
        .toolbarWithMeButton {
            ToolbarItem(placement: .navigation) {
                Button("Toggle Sidebar", systemImage: BarItem.toggleSidebar.symbol, action: toggleSidebar)
                    .keyboardShortcut("s", modifiers: [.control, .command])
                    .controllerFocus(isInBar: true, shape: .circle, action: toggleSidebar)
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

    #if os(macOS)
    private func toggleSidebar() {
        showsChats.toggle()
    }
    #endif

    #if os(iOS)
    private var fillsScreenWithChat: Bool {
        guard sizeClass == .compact, case .chat = app.friendsDestination else { return false }
        return true
    }

    /// Both columns say the same, since a bar hidden by the chat alone comes back only once the
    /// chat has left.
    private var tabBar: Visibility {
        fillsScreenWithChat && !isReturningToChats ? .hidden : .visible
    }
    #endif

    var body: some View {
        columns
            .controllerPane(isAlone: sizeClass == .compact)
            .controllerBar()
            .chatActionConfirmation(menuRunner, title: menuRunner.flatMap { title(of: $0.scope) } ?? "")
            .task { await model.follow() }
            .task(id: model.searchText) { await model.messages.find(model.searchText) }
            .presentsSheet(isPresented: $isAddingGroup) {
                NewGroupView(model: model) { app.friendsDestination = .chat($0) }
                    .sheetSize()
                    .growsFrom(.newGroup, in: origins)
            }
            .presentsSheet(item: $groupInfo) { target in
                GroupInfoView(id: target.id, friends: model, pictures: players.pictures)
                    .sheetSize()
            }
            .failureAlert(model.failure, covered: app.presented != nil || isAddingGroup || groupInfo != nil) { model.failure = nil }
            .failureAlert(model.messages.failure) { model.messages.failure = nil }
    }

    @ViewBuilder
    private var chats: some View {
        if model.isOffline {
            Section {
                Label {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("This Device Is Offline")
                            .font(.headline)
                        Text("To play with friends near you, turn on Wi-Fi in Settings. You don’t need to join a network. Airplane mode can turn Wi-Fi off. Everyone else comes back when this device is online again.")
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
                    SentRequestRow(person: person, lastTried: model.lastTried(person), isUndelivered: model.isUndelivered(person), isOffline: model.isOffline)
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
        if !model.messages.found.isEmpty {
            Section("Messages") {
                ForEach(model.messages.found) { found in
                    Button { app.show(found) } label: {
                        FoundMessageRow(found: found, query: model.messages.query, title: model.burrow.conversations.list.title(of: found.scope).text)
                    }
                    .buttonStyle(.wholeArea)
                    .inputFocus(controllerRow == .message(found.id), .ring(.rounded(10)))
                    .id(FriendsRow.message(found.id))
                }
            }
        }
    }

    private var rows: [FriendsRow] {
        pages.map(FriendsRow.page) + model.messages.found.map { .message($0.id) }
    }

    private var pages: [FriendsDestination] {
        var rows: [FriendsDestination] = []
        if model.showsSavedMessages(titled: ChatTitle.saved.text) { rows.append(.chat(.own)) }
        if !model.requests.isEmpty { rows.append(.requests) }
        if !model.blocked.isEmpty { rows.append(.blocked) }
        rows += model.otherChats.map { .chat($0.id) }
        rows += model.sections.flatMap(\.rows).map { .chat($0.scope) }
        return rows
    }

    private func handle(_ command: InputCommand) -> Bool {
        switch command {
        case .move(let direction):
            guard direction == .up || direction == .down else { return false }
            let moved = GridSelection.moved(from: controllerRow ?? app.friendsDestination.map(FriendsRow.page), direction, columns: 1, sections: [rows])
            guard moved != controllerRow else { return false }
            controllerRow = moved
            return true
        case .activate:
            guard let row = controllerRow, rows.contains(row) else { return false }
            switch row {
            case .page(let page): app.friendsDestination = page
            case .message(let id): model.messages.found.first { $0.id == id }.map(app.show)
            }
            return true
        case .menu:
            guard case .page(.chat(let scope)) = controllerRow, let title = title(of: scope) else { return false }
            let runner = ChatActionRunner(scope: scope, model: model, showInfo: { showInfo(scope) }, ended: { ended($0, scope) })
            let panel = runner.panel(title: title)
            guard !panel.choices.isEmpty else { return false }
            menuRunner = runner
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
        case .pair(let person): app.open(.friend(PersonRef(person)))
        case .group(let group): groupInfo = GroupInfoTarget(id: group)
        }
    }

    private func ended(_ action: ChatAction, _ scope: Scope) {
        app.chatEnded(scope, by: action, in: model)
    }

    @ToolbarContentBuilder
    private var actions: some ToolbarContent {
        ToolbarItem {
            Button(action: addGroup) {
                Label("New Group", systemImage: BarItem.newGroup.symbol)
            }
            .disabled(model.groupCandidates.isEmpty)
            .controllerFocus(isInBar: true, shape: .circle, action: addGroup)
            .neutralTint()
        }
        .sheetOrigin(.newGroup, in: origins)
        ToolbarItem {
            Button(action: addFriend) {
                Label("Add Friend", systemImage: BarItem.addFriend.symbol)
            }
            .controllerFocus(isInBar: true, shape: .circle, action: addFriend)
            .neutralTint()
        }
        .sheetOrigin(.addFriend, in: origins)
    }

    private func addGroup() {
        isAddingGroup = true
    }

    private func addFriend() {
        app.open(.addFriend(nil))
    }
}

private extension View {
    func listRow(_ destination: FriendsDestination, controllerRow: FriendsRow?) -> some View {
        inputFocus(controllerRow == .page(destination), .ring(.rounded(10)))
            .id(FriendsRow.page(destination))
            .tag(destination)
    }

    @ViewBuilder
    func chatListStyle(isCompact: Bool) -> some View {
        #if os(iOS)
        if isCompact { listStyle(.plain) } else { listStyle(.sidebar) }
        #else
        self
        #endif
    }
}

private struct GroupInfoTarget: Identifiable {
    let id: GroupID
}
