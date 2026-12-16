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
    @Namespace private var picture
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.profileOrigin) private var profileOrigin
    @Environment(\.isOnGlass) private var isInGameMenu
    @Environment(AppModel.self) private var app

    private var burrow: Burrow { friends.burrow }
    private var counterpart: Person? {
        if case .pair(let id) = scope { burrow.friends.directory.person(id) } else { nil }
    }

    var body: some View {
        ZStack {
            if let view {
                MessagesList(view: view, friends: friends, mode: $mode, me: burrow.identity.me, isGroup: isGroup) { viewing = $0 }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        #if os(iOS)
        .overlay(alignment: .top) {
            if let openHeader {
                Color.clear
                    .frame(width: ChatHeader.nameReach, height: ChatHeader.overhang)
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
        }
        #endif
        .safeAreaBar(edge: .bottom) {
            Composer(friends: friends, picker: picker, mode: $mode, view: view) { text, media in await friends.send(text, media: media, to: scope, replying: mode.replyTarget) }
        }
        .mediaViewer(item: $viewing, store: friends.attachments)
        .sheet(isPresented: $showsGroupInfo) {
            if let activeGroup {
                GroupProfileView(id: activeGroup, model: friends)
                    .sheetSize()
                    .growsFrom(.picture, in: picture)
            }
        }
        .task { view = await friends.open(scope) }
        .task(id: scenePhase == .active ? view?.unread.map(\.id) : nil) {
            guard scenePhase == .active, let view else { return }
            await friends.markRead(in: view)
        }
    }

    private var title: ChatTitle { burrow.conversations.list.title(of: scope) }

    private var header: some View {
        ChatHeader(title: title, person: counterpart, isGroup: activeGroup != nil, open: openHeader)
            .environment(\.pictureOrigin, picture)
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
/// presence in one line above the messages. A tap opens the friend's page or an active group's
/// info, which the chat presents: a sheet declared here, inside the bar, never opens. The name
/// hangs below the bar, where the bar takes no touches, so the chat lays a tap target of its own
/// under it.
private struct ChatHeader: View {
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
            ChatAvatarView(title: title, person: person, size: 32)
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
    #else
    private var label: some View {
        VStack(spacing: -5) {
            ChatAvatarView(title: title, person: person, size: 48)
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
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .glassEffect(.regular.interactive(), in: .capsule)
        }
        .frame(height: Self.barHeight, alignment: .top)
        .contentShape(.rect)
    }

    static let barHeight: CGFloat = 44
    static let overhang: CGFloat = 26
    static let nameReach: CGFloat = 220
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
    @Binding var mode: ComposerMode
    let view: ConversationView?
    let send: (String, MediaSelection) async -> Bool
    @State private var draft = ""
    @FocusState private var focused: Bool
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
                    MediaPickerButton(picker: picker) {
                        Label("Add Photos or Videos", systemImage: "plus")
                            .labelStyle(.iconOnly)
                            .font(.title3.weight(.semibold))
                            .frame(width: Self.height, height: Self.height)
                            .glassEffect(.regular.interactive(), in: .circle)
                    }
                    .buttonStyle(.plain)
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
            .focused($focused)
            .onChange(of: mode) { _, mode in
                switch mode {
                case .message: break
                case .reply: focused = true
                case .edit(let message):
                    if case .text(let text) = message.content { draft = text }
                    focused = true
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
    let open: (MediaViewing) -> Void

    var body: some View {
        let rows = ConversationLayout.rows(for: view.messages, me: me, isGroup: isGroup)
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
            #if os(iOS)
            .contentMargins(.top, ChatHeader.overhang, for: .scrollContent)
            #endif
            .scrollDismissesKeyboard(.interactively)
            .onChange(of: rows.last?.id) { _, last in
                if let last { withAnimation { proxy.scrollTo(last, anchor: .bottom) } }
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
