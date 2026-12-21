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
    @State private var mode = ComposerMode.message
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
                MessagesList(view: view, friends: friends, mode: $mode, me: burrow.identity.me, isGroup: isGroup, topMargin: headerOverhang) { viewing = $0 }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        #if os(iOS)
        .overlay(alignment: .top) {
            if let openHeader, headerOverhang > 0 {
                Color.clear
                    .frame(width: ChatHeader.nameReach, height: headerOverhang)
                    .contentShape(.rect)
                    .onTapGesture(perform: openHeader)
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
                    .menuStyle(.button)
                    .buttonStyle(.borderless)
                    .fixedSize()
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
            Composer(friends: friends, picker: picker, chat: inviteChat, mode: $mode, view: view, isFocused: $isTyping) { text, media in
                let sent = await friends.send(text, media: media, to: scope, replying: mode.replyTarget)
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
        .task(id: scenePhase == .active && view != nil ? friends.unread(in: scope) : nil) {
            guard scenePhase == .active, view != nil else { return }
            await friends.markRead(in: scope)
        }
    }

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
                    .font(.system(size: 8, weight: .bold))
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
    }
}

/// The bar under a chat: a glass "+" for photos and videos, a glass text field and, once there is
/// something to send, a solid send button at the field's end. The button lies over the glass
/// container, since the container draws its glass over anything inside it that isn't a glass
/// view's own content. The draft lives here and nowhere else, so typing redraws only this bar,
/// never the messages, and the field keeps its size, so only the button animates. What comes and
/// goes above the field (the message being answered or edited, the picked photos) flows out of
/// the field's glass and back into it.
private struct Composer: View {
    static let height: CGFloat = 40

    let friends: FriendsModel
    let picker: MediaPicker
    let chat: InviteChat?
    @Binding var mode: ComposerMode
    let view: ConversationView?
    let isFocused: FocusState<Bool>.Binding
    let send: (String, MediaSelection) async -> Bool
    @State private var draft = ""
    @Namespace private var glass

    private var canSend: Bool { friends.canSend(text: draft, media: picker.selection) && !picker.isImporting }

    var body: some View {
        GlassEffectContainer(spacing: 8) {
            VStack(alignment: .leading, spacing: 8) {
                if let view, mode != .message {
                    ModeBanner(mode: $mode, view: view)
                        .glassEffectID("mode", in: glass)
                }
                if !picker.selection.isEmpty || picker.isImporting {
                    HStack {
                        PickedMediaStrip(picker: picker, size: 56)
                        if picker.isImporting { ProgressView().controlSize(.small) }
                    }
                }
                ForEach(picker.problems, id: \.self) { problem in
                    Label(problem.message, systemImage: "exclamationmark.triangle")
                        .font(.footnote)
                        .foregroundStyle(.orange)
                }
                HStack(alignment: .bottom, spacing: 8) {
                    AttachMenu(picker: picker, chat: chat)
                        .frame(width: Self.height, height: Self.height)
                    field
                }
            }
        }
        .overlay(alignment: .bottomTrailing) {
            SendButton(isVisible: canSend, action: submit)
                .padding(4)
        }
        .padding(.horizontal)
        .padding(.vertical, 8)
        .animation(.smooth(duration: 0.3), value: mode)
        .animation(.smooth(duration: 0.3), value: picker.selection.isEmpty && !picker.isImporting)
    }

    private var field: some View {
        TextField("Message", text: $draft, axis: .vertical)
            .focused(isFocused)
            .onChange(of: mode) { _, mode in
                switch mode {
                case .message: break
                case .reply: isFocused.wrappedValue = true
                case .edit(let message):
                    if case .text(let text) = message.content { draft = text }
                    isFocused.wrappedValue = true
                }
            }
            .lineLimit(1...5)
            .textFieldStyle(.plain)
            .padding(.leading, 14)
            .padding(.trailing, 44)
            .padding(.vertical, 9)
            .frame(minHeight: Self.height)
            .glassEffect(.regular.interactive(), in: .rect(cornerRadius: 20))
            .glassEffectID("field", in: glass)
            .onSubmit(submit)
    }

    private func submit() {
        let (text, media) = (draft, picker.selection)
        if case .edit(let message) = mode {
            guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
            draft = ""
            mode = .message
            Task { if !(await friends.edit(message, to: text)) { draft = text; mode = .edit(message) } }
            return
        }
        guard friends.canSend(text: text, media: media) else { return }
        draft = ""
        let replying = mode
        mode = .message
        picker.finish()
        Task {
            if !(await send(text, media)) {
                mode = replying
                draft = text
                picker.selection = media
            }
        }
    }
}

/// The "+" beside the field: photos and videos, files of any kind, and an invitation to play,
/// into the room the player hosts or, without one, through a game picked here. Over a running
/// game only the hosted room is offered, since picking a game would leave the one being played.
private struct AttachMenu: View {
    let picker: MediaPicker
    let chat: InviteChat?
    @Environment(AppModel.self) private var app
    @Environment(\.isOnGlass) private var isInGameMenu
    @State private var isPickingMedia = false
    @State private var isPickingFiles = false
    @State private var games: [Game] = []

    var body: some View {
        Menu {
            Section {
                Button("Photos and Videos", systemImage: "photo.on.rectangle") { isPickingMedia = true }
                Button("File", systemImage: "doc") { isPickingFiles = true }
            }
            .disabled(!picker.canAdd)
            if let chat {
                if let room = app.play.hostedFriendRoom {
                    Button("Invite to \(room.spec.gameName)", systemImage: "gamecontroller") {
                        Task { _ = await app.play.inviteToHostedRoom(chat) }
                    }
                } else if !isInGameMenu {
                    Menu("Invite to Play", systemImage: "gamecontroller") {
                        PlayTogetherGames(games: games, chat: chat)
                    }
                }
            }
        } label: {
            Label("Attach", systemImage: "plus")
                .labelStyle(.iconOnly)
                .font(.title3.weight(.semibold))
                .frame(width: Composer.height, height: Composer.height)
                .glassEffect(.regular.interactive(), in: .circle)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .picksMedia(into: picker, isPresented: $isPickingMedia)
        .picksFiles(into: picker, isPresented: $isPickingFiles)
        .findsGamesToPlayTogether($games)
        .task { await app.play.refreshHostedRoom() }
    }
}

/// Above the field while answering or editing: what it is about and a button to drop it.
private struct ModeBanner: View {
    @Binding var mode: ComposerMode
    let view: ConversationView

    var body: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                switch mode {
                case .reply(let message):
                    switch view.senderName(of: message) {
                    case .friend(let name): Text("Replying to \(name)")
                    default: Text("Replying")
                    }
                    Text(verbatim: message.preview).foregroundStyle(.secondary).lineLimit(1)
                case .edit(let message):
                    Text("Editing")
                    Text(verbatim: message.preview).foregroundStyle(.secondary).lineLimit(1)
                case .message:
                    EmptyView()
                }
            }
            .font(.caption)
            Spacer()
            Button { mode = .message } label: { Label("Cancel", systemImage: "xmark.circle.fill").labelStyle(.iconOnly) }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .glassEffect(.regular, in: .rect(cornerRadius: 16))
    }
}

private struct SendButton: View {
    let isVisible: Bool
    let action: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button(action: action) {
            Label("Send", systemImage: "arrow.up")
                .labelStyle(.iconOnly)
                .font(.system(size: 17, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 32, height: 32)
                .background(Color.accentColor, in: .circle)
        }
        .buttonStyle(.plain)
        .keyboardShortcut(.return, modifiers: .command)
        .disabled(!isVisible)
        .allowsHitTesting(isVisible)
        .accessibilityHidden(!isVisible)
        .scaleEffect(isVisible || reduceMotion ? 1 : 0.55)
        .opacity(isVisible ? 1 : 0)
        .animation(reduceMotion ? .easeOut(duration: 0.12) : .snappy(duration: 0.22), value: isVisible)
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

    var body: some View {
        let rows = ConversationLayout.rows(for: view.messages.filter { !$0.isTraffic }, me: me, isGroup: isGroup)
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 0) {
                    if view.hasOlder {
                        AsyncButton("Show Earlier Messages") { try? await view.loadOlder() }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 8)
                    }
                    BackfillNote(state: view.backfill)
                    ForEach(rows) { row in
                        switch row {
                        case .timestamp(let date):
                            TimestampHeading(date: date)
                        case .bubble(let bubble):
                            MessageRow(bubble: bubble, view: view, friends: friends, mode: $mode, open: open)
                                .padding(.top, bubble.startsRun ? 8 : 2)
                        }
                    }
                }
                .padding(.horizontal)
            }
            .defaultScrollAnchor(.bottom)
            .contentMargins(.top, topMargin, for: .scrollContent)
            .scrollDismissesKeyboard(.interactively)
            .onChange(of: rows.last?.id) { _, last in
                if let last { withAnimation { proxy.scrollTo(last, anchor: .bottom) } }
            }
            .onScrollGeometryChange(for: Viewport.self) { geometry in
                Viewport(height: geometry.visibleRect.height, reachesEnd: geometry.visibleRect.maxY >= geometry.contentSize.height - 1)
            } action: { old, new in
                if new.height < old.height, old.reachesEnd, !new.reachesEnd, let last = rows.last?.id {
                    proxy.scrollTo(last, anchor: .bottom)
                }
            }
        }
    }

    /// The part of the messages in view. When it gets shorter (the keyboard comes up, the panel
    /// around the chat shrinks) while the newest message was in view, the newest stays in view.
    private struct Viewport: Equatable {
        var height: CGFloat
        var reachesEnd: Bool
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
