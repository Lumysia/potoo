import PotooAppModel
import PotooInterface
import SwiftUI
import BurrowCore

/// A chat. The page is one container from the start, with the messages arriving inside it, so
/// what its bar shows comes with the page; set on the messages alone, the bar's contents would
/// be rebuilt once they load and show only after the page has arrived.
struct ConversationScreen: View {
    let friends: FriendsModel
    let scope: Scope
    @State private var view: ConversationView?
    @State private var picker = MediaPicker(limit: MediaLimits.messageItems)
    @State private var viewing: MediaViewing?
    @State private var composer = ComposerModel()
    @State private var showsGroupInfo = false
    @FocusState private var isTyping: Bool
    @Namespace private var picture
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.profileOrigin) private var profileOrigin
    @Environment(\.isOnGlass) private var isInGameMenu
    @Environment(\.verticalSizeClass) private var height
    @Environment(AppModel.self) private var app
    @Environment(PlayersModel.self) private var players

    private var burrow: Burrow { friends.burrow }
    private var counterpart: Person? {
        if case .pair(let id) = scope { burrow.friends.directory.person(id) } else { nil }
    }

    var body: some View {
        ZStack {
            if let view {
                MessagesList(view: view, friends: friends, mode: $composer.mode, me: burrow.identity.me, isGroup: isGroup, topMargin: headerOverhang) { viewing = $0 }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        #if os(iOS)
        .overlay(alignment: .top) {
            if let openHeader, headerOverhang > 0 {
                Button(action: openHeader) {
                    Color.clear
                        .frame(width: ChatHeader.nameReach, height: headerOverhang)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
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
                        .buttonStyle(.bordered)
                }
                menu
            }
            .padding(.horizontal)
            .padding(.vertical, 8)
        }
        #else
        .toolbar {
            ToolbarItem(placement: .principal) { header }
                .sharedBackgroundVisibility(.hidden)
            if let room = openRoom {
                ToolbarItem(placement: .primaryAction) { JoinRoomButton(room: room) }
            }
            if !isInGameMenu {
                ToolbarItem(placement: .primaryAction) { menu }
            }
        }
        .toolbarVisibility(isTyping && height == .compact ? .hidden : .automatic, for: .navigationBar)
        #endif
        .safeAreaBar(edge: .bottom) {
            Composer(friends: friends, model: composer, picker: picker, chat: inviteChat, view: view, isFocused: $isTyping) { outgoing, media in
                let sent = await friends.send(outgoing.text, media: media, to: scope, replying: outgoing.mode.replyTarget)
                if sent, !media.isEmpty { ServingWindow.open() }
                return sent
            }
        }
        .mediaViewer(item: $viewing, store: friends.attachments)
        .sheet(isPresented: $showsGroupInfo) {
            if let activeGroup {
                GroupInfoView(id: activeGroup, friends: friends, pictures: players.pictures)
                    .sheetSize()
                    .growsFrom(.picture, in: picture)
            }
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
        ChatMenu(scope: scope, title: title.text, model: friends, showInfo: { openHeader?() }) { action in
            app.chatEnded(scope, by: action, in: friends)
        }
        .id(scope)
    }

    /// What a tap on the header does: the friend's page or the group's info, grown out of the
    /// header's picture; nothing for Saved Messages or a group the player has left.
    private var openHeader: (() -> Void)? {
        if let counterpart {
            if isInGameMenu { return nil }
            return {
                profileOrigin?.wrappedValue = picture
                app.open(.friend(PotooInterface.PersonID(counterpart.id.description)))
            }
        }
        return activeGroup == nil ? nil : { showsGroupInfo = true }
    }

    /// The group this chat is in, while the player is still a member.
    private var activeGroup: BurrowCore.GroupID? {
        guard case .group(let id) = scope, burrow.friends.directory.groups[id]?.myRole != nil else { return nil }
        return id
    }

    /// Who an invitation to play from this chat goes to: a friend, or a group the player is in.
    private var inviteChat: InviteChat? {
        if let counterpart, counterpart.relation == .friend { return .person(PotooInterface.PersonID(counterpart.id.description)) }
        return activeGroup.map { .group(PotooInterface.GroupID($0.description)) }
    }

    /// The room the friend is in, while it has a free seat.
    private var openRoom: PotooInterface.FriendRoom? {
        counterpart.flatMap { friends.room(of: $0) }.flatMap { $0.players < $0.capacity ? $0 : nil }
    }

    private var isGroup: Bool {
        if case .group = scope { true } else { false }
    }
}

/// Who a chat is with, the way Messages shows it on each platform: on iPhone and iPad the
/// picture in the bar with the name on glass hanging under it, on the Mac the picture, name and
/// presence in one line above the messages. Where height is short, as on an iPhone held
/// sideways, picture and name share one line inside the bar and leave the height to the
/// messages. A tap opens the friend's page or an active group's info, which the chat presents:
/// a sheet declared here, inside the bar, never opens. The hanging name is below the bar, where
/// the bar takes no touches, so the chat lays a tap target of its own under it.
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
                if let person {
                    PresenceText(presence: person.presence)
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

    /// How far the header hangs below the bar, which the messages keep clear.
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
    let me: BurrowCore.PersonID
    let isGroup: Bool
    let topMargin: CGFloat
    let open: (MediaViewing) -> Void
    @State private var following = EndFollowing()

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
                            MessageRow(bubble: bubble, view: view, friends: friends, mode: $mode, open: open, isNewest: row.id == rows.last?.id)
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
        case .fetching(_, let received, let total):
            HStack {
                ProgressView()
                if let total {
                    Text("Bringing back earlier messages: \(received) of \(total)")
                } else {
                    Text("Bringing back earlier messages")
                }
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
