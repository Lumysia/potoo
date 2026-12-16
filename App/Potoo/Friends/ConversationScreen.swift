import PotooAppModel
import PotooInterface
import SwiftUI
import BurrowCore

struct ConversationScreen: View {
    let friends: FriendsModel
    let scope: Scope
    @State private var view: ConversationView?
    @State private var picker = MediaPicker(limit: MediaLimits.messageItems)
    @State private var viewing: MediaViewing?
    @State private var mode = ComposerMode.message
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.horizontalSizeClass) private var sizeClass

    private var burrow: Burrow { friends.burrow }
    private var counterpart: Person? {
        if case .pair(let id) = scope { burrow.friends.directory.person(id) } else { nil }
    }

    var body: some View {
        ZStack {
            if let view {
                MessagesList(view: view, friends: friends, mode: $mode, me: burrow.identity.me, isGroup: isGroup) { viewing = $0 }
            } else {
                ProgressView()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .toolbarTitleDisplayMode(.inline)
        #if os(macOS)
        .navigationTitle(title.text)
        .safeAreaBar(edge: .top) {
            HStack {
                ChatHeader(title: title, person: counterpart, scope: scope, burrow: burrow)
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
        .navigationTitle("")
        .safeAreaInset(edge: .top, spacing: 0) {
            ChatHeader(title: title, person: counterpart, scope: scope, burrow: burrow)
                .padding(.horizontal, 76)
                .padding(.top, -44)
                .padding(.bottom, 6)
        }
        .toolbar {
            if let room = openRoom {
                ToolbarItem(placement: .primaryAction) { JoinRoomButton(room: room) }
            }
        }
        .toolbar(sizeClass == .compact ? .hidden : .automatic, for: .tabBar)
        #endif
        .safeAreaBar(edge: .bottom) {
            Composer(friends: friends, picker: picker, mode: $mode, view: view) { text, media in await friends.send(text, media: media, to: scope, replying: mode.replyTarget) }
        }
        .mediaViewer(item: $viewing, store: friends.attachments)
        .task { view = await friends.open(scope) }
        .task(id: scenePhase == .active ? view?.unread.map(\.id) : nil) {
            guard scenePhase == .active, let view else { return }
            await friends.markRead(in: view)
        }
    }

    private var title: ChatTitle { burrow.conversations.list.title(of: scope) }

    /// The room the friend is in, while it has a free seat.
    private var openRoom: PotooInterface.FriendRoom? {
        counterpart.flatMap { friends.room(of: $0) }.flatMap { $0.players < $0.capacity ? $0 : nil }
    }

    private var isGroup: Bool {
        if case .group = scope { true } else { false }
    }
}

private struct ChatHeader: View {
    let title: ChatTitle
    let person: Person?
    let scope: Scope
    let burrow: Burrow
    @Environment(AppModel.self) private var app
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var avatar
    @State private var showsProfile = false
    private var origin: SheetOrigin? { reduceMotion ? nil : .chatAvatar }

    private var group: BurrowCore.GroupID? {
        guard case .group(let id) = scope, burrow.friends.directory.groups[id]?.myRole != nil else { return nil }
        return id
    }

    var body: some View {
        if let person {
            let id = PotooInterface.PersonID(person.id.description)
            Button {
                #if os(macOS)
                app.open(.friend(id))
                #else
                showsProfile = true
                #endif
            } label: {
                label
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("\(person.displayName), Profile"))
            #if os(iOS)
            .sheet(isPresented: $showsProfile) {
                FriendProfileSheet(person: id)
                    .sheetSize()
                    .growsFrom(origin, in: avatar)
            }
            #endif
        } else if let group {
            Button { showsProfile = true } label: { label }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("Group Info"))
                .accessibilityValue(Text(verbatim: title.text))
                .sheet(isPresented: $showsProfile) {
                    GroupProfileView(id: group, model: app.friends(on: burrow))
                        .sheetSize()
                        .growsFrom(origin, in: avatar)
                }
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
                .matchedTransitionSource(id: SheetOrigin.chatAvatar, in: avatar) { source in
                    source.clipShape(.rect(cornerRadius: 24))
                }
            HStack(spacing: 3) {
                Text(verbatim: title.text)
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
                if person != nil || group != nil {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 8, weight: .bold))
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .glassEffect(.regular.interactive(), in: .capsule)
        }
        .contentShape(.rect)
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
/// something to send, a prominent send button inside the field's end. The draft lives here and
/// nowhere else, so typing redraws only this bar, never the messages, and the field keeps its
/// size, so only the button animates. What comes and goes above the field (the message being
/// answered or edited, the picked photos) flows out of the field's glass and back into it.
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
            .overlay(alignment: .bottomTrailing) {
                SendButton(isVisible: canSend, action: submit)
                    .padding(4)
            }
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
