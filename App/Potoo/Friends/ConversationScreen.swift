import BurrowCore
import PotooAppModel
import PotooBurrow
import PotooInterface
import SwiftUI

/// One container from the start: set on the messages alone, the bar's contents would be rebuilt
/// once they load and show only after the page has arrived.
struct ConversationScreen: View {
    let friends: FriendsModel
    let scope: Scope
    @State private var view: ConversationView?
    @State private var picker = MediaPicker(limit: MediaLimits.messageItems)
    @State private var viewing: MediaViewing?
    @State private var composer = ComposerModel()
    @State private var showsGroupInfo = false
    @State private var info: MessageInfoTarget?
    @State private var forwarding: Message?
    @State private var isSearching = false
    @FocusState private var isTyping: Bool
    @Namespace private var picture
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.profileOrigin) private var profileOrigin
    @Environment(\.isOnGlass) private var isInGameMenu
    @Environment(\.verticalSizeClass) private var height
    @Environment(\.horizontalSizeClass) private var width
    @Environment(AppModel.self) private var app
    @Environment(PlayersModel.self) private var players

    private var burrow: Burrow { friends.burrow }
    private var counterpart: Person? {
        if case .pair(let id) = scope { burrow.friends.directory.person(id) } else { nil }
    }

    var body: some View {
        ZStack {
            if let view {
                MessagesList(view: view, friends: friends, mode: $composer.mode, me: burrow.identity.me, isGroup: isGroup, topMargin: headerOverhang, showInfo: { info = MessageInfoTarget(id: $0) }, forward: { forwarding = $0 }) { viewing = $0 }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        #if os(iOS)
        .overlay(alignment: .top) {
            if let openHeader, headerOverhang > 0 {
                Button(action: openHeader) {
                    Color.clear
                        .frame(width: ChatHeader.nameReach, height: headerOverhang)
                }
                .buttonStyle(.wholeArea)
                .accessibilityHidden(true)
            }
        }
        #endif
        .navigationTitle(title.text)
        .toolbarTitleDisplayMode(.inline)
        #if os(macOS)
        .safeAreaBar(edge: .top) {
            HStack {
                header
                Spacer()
                if let room = openRoom {
                    JoinRoomButton(room: room)
                        .secondaryButton()
                }
                callButton
                menu
            }
            .padding(.horizontal)
            .padding(.vertical, 8)
        }
        .safeAreaBar(edge: .top, spacing: 0) { callBar }
        #else
        .toolbar {
            ToolbarItem(placement: .principal) { header }
                .sharedBackgroundVisibility(.hidden)
            if let room = openRoom {
                ToolbarItem(placement: .primaryAction) { JoinRoomButton(room: room) }
                ToolbarSpacer(.fixed, placement: .primaryAction)
            }
            if !isInGameMenu {
                ToolbarItem(placement: .primaryAction) { callButton }
                ToolbarItem(placement: .primaryAction) { menu }
            }
        }
        .safeAreaBar(edge: .top, spacing: 0) {
            callBar
                .padding(.top, headerOverhang)
        }
        .toolbarVisibility(isTyping && height == .compact ? .hidden : .automatic, for: .navigationBar)
        #endif
        .safeAreaBar(edge: .bottom) {
            if let outdated = friends.outdatedGroup(in: scope) {
                OutdatedGroupBar(group: outdated, friends: friends)
            } else {
                Composer(friends: friends, model: composer, picker: picker, chat: inviteChat, view: view, isFocused: $isTyping) { outgoing, media in
                    let sent = await friends.send(outgoing.text, media: media, to: scope, replying: outgoing.mode.replyTarget)
                    if sent, !media.isEmpty { ServingWindow.open() }
                    return sent
                }
            }
        }
        .mediaViewer(item: $viewing, store: friends.attachments)
        .presentsSheet(isPresented: $showsGroupInfo) {
            if let activeGroup {
                GroupInfoView(id: activeGroup, friends: friends, pictures: players.pictures)
                    .takesReports()
                    .sheetSize()
                    .growsFrom(.picture, in: picture)
            }
        }
        .presentsSheet(item: $info) { target in
            if let view {
                MessageInfoView(id: target.id, view: view, friends: friends)
                    .takesReports()
                    .sheetSize()
            }
        }
        .presentsSheet(item: $forwarding) { message in
            ForwardSheet(message: message, model: app.friends(on: burrow))
                .sheetSize()
        }
        .presentsSheet(isPresented: $isSearching) {
            ChatSearchSheet(scope: scope, burrow: burrow) { app.messageToShow = $0 }
                .sheetSize()
        }
        .task { view = await friends.open(scope) }
        .task(id: isShown) { await friends.keepRead(scope, isShown: isShown) }
    }

    private var isShown: Bool { scenePhase == .active && view != nil }

    private var title: ChatTitle { burrow.conversations.list.title(of: scope) }

    private var header: some View {
        ChatHeader(scope: scope, title: title, person: counterpart, isGroup: activeGroup != nil, open: openHeader)
            .environment(\.pictureOrigin, picture)
            .environment(\.verticalSizeClass, height)
    }

    private var headerOverhang: CGFloat { ChatHeader.overhang(in: height) }

    private var menu: some View {
        ChatMenu(scope: scope, title: title.text, model: friends, search: { isSearching = true }, showInfo: { openHeader?() }) { action in
            app.chatEnded(scope, by: action, in: friends)
        }
        .id(scope)
    }

    @ViewBuilder
    private var callButton: some View {
        if let calls = app.calls, inviteChat != nil {
            CallButton(calls: calls, scope: scope)
        }
    }

    @ViewBuilder
    private var callBar: some View {
        if let calls = app.calls, inviteChat != nil {
            ChatCallBar(calls: calls, scope: scope, carriesCall: coversTabBar)
        }
    }

    /// On a small screen the chat hides the tab bar and the running call above it.
    private var coversTabBar: Bool {
        #if os(iOS)
        width == .compact && height != .compact && !isInGameMenu
        #else
        false
        #endif
    }

    private var openHeader: (() -> Void)? {
        if let counterpart {
            if isInGameMenu { return nil }
            return {
                profileOrigin?.wrappedValue = picture
                app.open(.friend(PersonRef(counterpart.id)))
            }
        }
        return activeGroup == nil ? nil : { showsGroupInfo = true }
    }

    private var activeGroup: GroupID? {
        guard case .group(let id) = scope, burrow.friends.directory.groups[id]?.myRole != nil else { return nil }
        return id
    }

    private var inviteChat: InviteChat? {
        if let counterpart, counterpart.relation == .friend { return .person(PersonRef(counterpart.id)) }
        return activeGroup.map { .group(GroupRef($0)) }
    }

    private var openRoom: PotooInterface.FriendRoom? {
        counterpart.flatMap { friends.room(of: $0) }.flatMap { $0.players < $0.capacity ? $0 : nil }
    }

    private var isGroup: Bool {
        if case .group = scope { true } else { false }
    }
}

/// A sheet declared inside the bar never opens, so the chat presents it. The hanging name is below
/// the bar, where the bar takes no touches, so the chat lays a tap target under it.
private struct ChatHeader: View {
    let scope: Scope
    let title: ChatTitle
    let person: Person?
    let isGroup: Bool
    let open: (() -> Void)?

    var body: some View {
        if let open {
            Button(action: open) { label }
                .buttonStyle(.plain)
                .controllerFocus(shape: .capsule, action: open)
                .accessibilityLabel(isGroup ? Text("Group Info") : Text("\(title.text), Profile"))
                .accessibilityValue(isGroup ? Text(verbatim: title.text) : Text(verbatim: ""))
        } else {
            label
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.isHeader)
        }
    }

    #if os(macOS)
    private var label: some View {
        HStack(spacing: 10) {
            ChatAvatarView(scope: scope, size: 32)
            VStack(alignment: .leading, spacing: 0) {
                Text(verbatim: title.text)
                    .font(.headline)
                if let presence = person?.sharedPresence {
                    PresenceText(presence: presence)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .contentShape(.rect)
    }

    static func overhang(in height: UserInterfaceSizeClass?) -> CGFloat { 0 }
    #else
    @Environment(\.verticalSizeClass) private var height
    @ScaledMetric(relativeTo: .caption) private var chevron: CGFloat = 8

    @ViewBuilder
    private var label: some View {
        if Self.overhang(in: height) == 0 {
            HStack(spacing: 6) {
                ChatAvatarView(scope: scope, size: 28)
                name
            }
            .padding(EdgeInsets(top: 3, leading: 3, bottom: 3, trailing: 10))
            .glassEffect(.regular.interactive(), in: .capsule)
        } else {
            VStack(spacing: -5) {
                ChatAvatarView(scope: scope, size: 48)
                name
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .glassEffect(.regular.interactive(), in: .capsule)
            }
            .frame(height: Self.barHeight, alignment: .top)
            .contentShape(.rect)
        }
    }

    private var name: some View {
        HStack(spacing: 3) {
            Text(verbatim: title.text)
                .font(.caption.weight(.semibold))
                .lineLimit(1)
            if open != nil {
                Image(systemName: "chevron.right")
                    .font(.system(size: chevron, weight: .bold))
                    .foregroundStyle(.secondary)
            }
        }
    }

    static let barHeight: CGFloat = 44
    static let nameReach: CGFloat = 220

    static func overhang(in height: UserInterfaceSizeClass?) -> CGFloat {
        height == .compact ? 0 : 26
    }
    #endif
}

private struct JoinRoomButton: View {
    let room: PotooInterface.FriendRoom
    @Environment(AppModel.self) private var app

    var body: some View {
        AsyncButton {
            app.play.failure = await app.play.join(room.pass)
        } label: {
            Label("Join", systemImage: "gamecontroller.fill")
        }
        .controllerFocus(shape: .capsule)
    }
}

private struct MessagesList: View {
    let view: ConversationView
    let friends: FriendsModel
    @Binding var mode: ComposerMode
    let me: PersonID
    let isGroup: Bool
    let topMargin: CGFloat
    let showInfo: (MessageID) -> Void
    let forward: (Message) -> Void
    let open: (MediaViewing) -> Void
    @State private var following = EndFollowing()
    @State private var shown: MessageID?
    @Environment(AppModel.self) private var app

    private var wanted: MessageID? {
        app.messageToShow.flatMap { $0.scope == view.scope ? $0.id : nil }
    }

    var body: some View {
        let rows = ConversationLayout.rows(for: view.messages, me: me, isGroup: isGroup)
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 0) {
                    if view.hasOlder {
                        AsyncButton("Show Earlier Messages") { try? await view.loadOlder() }
                            .controllerFocus(shape: .capsule)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 8)
                    }
                    BackfillNote(state: view.backfill)
                    ForEach(rows) { row in
                        switch row {
                        case .timestamp(let date):
                            TimestampHeading(date: date)
                        case .bubble(let bubble):
                            MessageRow(bubble: bubble, view: view, friends: friends, mode: $mode, showInfo: showInfo, forward: forward, open: open, isNewest: row.id == rows.last?.id)
                                .background(.tint.opacity(bubble.message.id == shown ? 0.2 : 0), in: .rect(cornerRadius: 18))
                                .padding(.top, bubble.startsRun ? 8 : 2)
                        }
                    }
                }
                .padding(.horizontal)
            }
            .defaultScrollAnchor(.bottom)
            .contentMargins(.top, topMargin, for: .scrollContent)
            .scrollDismissesKeyboard(.interactively)
            .onChange(of: rows.last?.id) { old, last in
                if let last, following.follows(from: old, in: rows) { withAnimation { proxy.scrollTo(last, anchor: .bottom) } }
            }
            .task(id: wanted) {
                guard let wanted else { return }
                let isLoaded = await friends.load(wanted, in: view)
                guard !Task.isCancelled else { return }
                if isLoaded { shown = wanted }
                app.messageToShow = nil
            }
            .onChange(of: shown) { _, shown in
                if let shown { proxy.scrollTo(ConversationRow.ID.message(shown), anchor: .center) }
            }
            .task(id: shown) {
                guard shown != nil, (try? await Task.sleep(for: .seconds(2))) != nil else { return }
                withAnimation { shown = nil }
            }
            .onScrollGeometryChange(for: EndFollowing.Viewport.self) { geometry in
                EndFollowing.Viewport(top: geometry.visibleRect.minY, height: geometry.visibleRect.height, contentHeight: geometry.contentSize.height)
            } action: { old, new in
                if following.moved(from: old, to: new), let last = rows.last?.id {
                    proxy.scrollTo(last, anchor: .bottom)
                }
            }
        }
    }
}

private struct BackfillNote: View {
    let state: BackfillState

    var body: some View {
        switch state {
        case .complete:
            EmptyView()
        case .fetching:
            HStack {
                ProgressView()
                Text("Bringing back earlier messages")
            }
            .font(.footnote)
            .foregroundStyle(.secondary)
        case .waitingForSource:
            Label("Earlier messages arrive when a device that has them comes online.", systemImage: "clock")
                .font(.footnote)
                .foregroundStyle(.secondary)
        case .missing:
            Label("Some earlier messages can’t be brought back.", systemImage: "exclamationmark.circle")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }
}
