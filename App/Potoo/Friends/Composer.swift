import BurrowCore
import PotooAppModel
import PotooInterface
import SwiftUI

/// The bar under a chat: a glass "+" for photos and videos, a glass text field and, once there is
/// something to send, a prominent glass send button at the field's end. The button lies over the
/// glass container, since the container draws its glass over anything inside it that isn't a glass
/// view's own content. Only this bar reads the draft, so typing redraws it and never the
/// messages, and the field keeps its size, so only the button animates. What comes and
/// goes above the field (the message being answered or edited, the picked photos) flows out of the
/// field's glass and back into it.
struct Composer: View {
    let friends: FriendsModel
    @Bindable var model: ComposerModel
    let picker: MediaPicker
    let chat: InviteChat?
    let view: ConversationView?
    let isFocused: FocusState<Bool>.Binding
    let send: (ComposerModel.Outgoing, MediaSelection) async -> Bool
    @Namespace private var glass
    @ScaledMetric(relativeTo: .body) private var scaledHeight: CGFloat = 40

    private var height: CGFloat { min(scaledHeight, 56) }
    private var canSend: Bool { friends.canSend(text: model.text, media: picker.selection) && !picker.isImporting }

    var body: some View {
        GlassEffectContainer(spacing: 8) {
            VStack(alignment: .leading, spacing: 8) {
                if let view, model.mode != .message {
                    ModeBanner(mode: $model.mode, view: view)
                        .glassEffectID("mode", in: glass)
                }
                if !picker.selection.isEmpty || picker.isImporting {
                    HStack {
                        PickedMediaStrip(picker: picker, size: 56)
                        if picker.isImporting { ProgressView().controlSize(.small) }
                    }
                }
                ForEach(picker.problems, id: \.self) { problem in
                    Label {
                        Text(problem.message)
                            .foregroundStyle(.secondary)
                    } icon: {
                        Image(systemName: "exclamationmark.triangle")
                            .foregroundStyle(Theme.warning)
                    }
                    .font(.footnote)
                }
                HStack(alignment: .bottom, spacing: 8) {
                    AttachMenu(side: height, picker: picker, chat: chat)
                        .frame(width: height, height: height)
                    field
                }
            }
        }
        .overlay(alignment: .bottomTrailing) {
            SendButton(side: height - 8, isVisible: canSend, action: submit)
                .padding(4)
        }
        .padding(.horizontal)
        .padding(.vertical, 8)
        .animation(.smooth(duration: 0.3), value: model.mode)
        .animation(.smooth(duration: 0.3), value: picker.selection.isEmpty && !picker.isImporting)
    }

    private var field: some View {
        TextField("Message", text: $model.text, axis: .vertical)
            .focused(isFocused)
            .controllerField(isFocused)
            .onChange(of: model.mode) { _, mode in
                if mode != .message { isFocused.wrappedValue = true }
            }
            .lineLimit(1...5)
            .textFieldStyle(.plain)
            .padding(.leading, 14)
            .padding(.trailing, height + 4)
            .padding(.vertical, 9)
            .frame(minHeight: height)
            .glassEffect(.regular.interactive(), in: .rect(cornerRadius: 20))
            .glassEffectID("field", in: glass)
            .onSubmit(submit)
    }

    private func submit() {
        if case .edit(let message) = model.mode {
            guard !model.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
            let outgoing = model.take()
            Task { if !(await friends.edit(message, to: outgoing.text)) { model.putBack(outgoing) } }
            return
        }
        let media = picker.selection
        guard friends.canSend(text: model.text, media: media) else { return }
        let outgoing = model.take()
        picker.finish()
        Task {
            if !(await send(outgoing, media)) {
                model.putBack(outgoing)
                picker.putBack(media)
            }
        }
    }
}

/// The "+" beside the field: photos and videos, files of any kind, and an invitation to play,
/// into the room the player hosts or, without one, through a game picked here. Over a running
/// game only the hosted room is offered, since picking a game would leave the one being played.
private struct AttachMenu: View {
    let side: CGFloat
    let picker: MediaPicker
    let chat: InviteChat?
    @Environment(AppModel.self) private var app
    @Environment(\.isOnGlass) private var isInGameMenu
    @State private var isPickingMedia = false
    @State private var isPickingFiles = false
    @State private var games: [Game] = []

    var body: some View {
        if let invitations {
            menu.controllerOpens(invitations, shape: .circle)
        } else {
            menu
        }
    }

    private var menu: some View {
        Menu {
            Section {
                Button("Photos and Videos", systemImage: "photo.on.rectangle") { isPickingMedia = true }
                Button("File", systemImage: "doc") { isPickingFiles = true }
            }
            .disabled(!picker.canAdd)
            if let chat {
                if let room = app.play.hostedFriendRoom {
                    ChoiceButton(choice: hostedInvite(room, chat))
                } else if !isInGameMenu {
                    Menu("Invite to Play", systemImage: "gamecontroller") {
                        PlayTogetherGames(games: games, chat: chat)
                    }
                }
            }
        } label: {
            Label("Attach", systemImage: "plus")
        }
        .font(.title3.weight(.semibold))
        .glassCircle(side: side)
        .picksMedia(into: picker, isPresented: $isPickingMedia)
        .picksFiles(into: picker, isPresented: $isPickingFiles)
        .findsGamesToPlayTogether($games)
        .task { await app.play.refreshHostedRoom() }
    }

    /// What a controller's panel offers from the menu: the invitation, since it can't pick photos
    /// or files.
    private var invitations: ChoiceList? {
        guard let chat else { return nil }
        if let room = app.play.hostedFriendRoom {
            return ChoiceList(id: "invite-hosted", title: Text("Invite to Play"), choices: [hostedInvite(room, chat)])
        }
        return isInGameMenu ? nil : PlayTogetherGames.choices(games, inviting: chat, app: app)
    }

    private func hostedInvite(_ room: RoomState, _ chat: InviteChat) -> Choice {
        Choice(id: "hosted", title: Text("Invite to \(room.spec.gameName)"), systemImage: "gamecontroller") {
            Task { _ = await app.play.inviteToHostedRoom(chat) }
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
    let side: CGFloat
    let isVisible: Bool
    let action: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button(action: action) {
            Label("Send", systemImage: "arrow.up")
                .font(.system(size: side * 17 / 32, weight: .bold))
        }
        .glassCircle(side: side, look: .prominent)
        .keyboardShortcut(.return, modifiers: .command)
        .controllerFocus(shape: .circle, action: action)
        .disabled(!isVisible)
        .allowsHitTesting(isVisible)
        .accessibilityHidden(!isVisible)
        .scaleEffect(isVisible || reduceMotion ? 1 : 0.55)
        .opacity(isVisible ? 1 : 0)
        .animation(reduceMotion ? .easeOut(duration: 0.12) : .snappy(duration: 0.22), value: isVisible)
    }
}
