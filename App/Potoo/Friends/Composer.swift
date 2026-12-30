import BurrowCore
import PotooAppModel
import PotooInterface
import SwiftUI

struct Composer: View {
    let friends: FriendsModel
    @Bindable var model: ComposerModel
    let picker: MediaPicker
    let chat: InviteChat?
    let view: ConversationView?
    let isFocused: FocusState<Bool>.Binding
    let send: (ComposerModel.Outgoing, MediaSelection) async -> Bool

    var body: some View {
        ComposerBar(prompt: "Message", text: $model.text, picker: picker, banner: banner, isFocused: isFocused, canSend: friends.canSend(text: model.text, media: picker.selection), submit: submit) {
            AttachMenu(picker: picker, chat: chat)
        }
        .onChange(of: model.mode) { _, mode in
            if mode != .message { isFocused.wrappedValue = true }
        }
    }

    private var banner: ComposerBanner? {
        guard let view else { return nil }
        let cancel = { model.mode = .message }
        switch model.mode {
        case .message:
            return nil
        case .reply(let message):
            let title = view.senderName(of: message).ofOther.map { Text("Replying to \($0)") } ?? Text("Replying")
            return ComposerBanner(title: title, detail: message.preview, cancel: cancel)
        case .edit(let message):
            return ComposerBanner(title: Text("Editing"), detail: message.preview, cancel: cancel)
        }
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

private struct AttachMenu: View {
    let picker: MediaPicker
    let chat: InviteChat?
    @Environment(AppModel.self) private var app
    @Environment(\.isOnGlass) private var isInGameMenu
    @State private var isPickingMedia = false
    @State private var isPickingFiles = false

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
                    ChoiceButton(choice: invite(chat))
                }
            }
        } label: {
            Label("Attach", systemImage: "plus")
        }
        .picksMedia(into: picker, isPresented: $isPickingMedia)
        .picksFiles(into: picker, isPresented: $isPickingFiles)
        .task { await app.play.refreshHostedRoom() }
    }

    private var invitations: ChoiceList? {
        guard let chat else { return nil }
        if let room = app.play.hostedFriendRoom {
            return ChoiceList(id: "invite-hosted", title: Text("Invite to Play"), choices: [hostedInvite(room, chat)])
        }
        return isInGameMenu ? nil : ChoiceList(id: "invite", title: Text("Invite to Play"), choices: [invite(chat)])
    }

    private func invite(_ chat: InviteChat) -> Choice {
        Choice(id: "invite", title: Text("Invite to Play"), systemImage: "gamecontroller") { app.present(.playTogether(chat)) }
    }

    private func hostedInvite(_ room: RoomState, _ chat: InviteChat) -> Choice {
        Choice(id: "hosted", title: Text("Invite to \(room.gameName)"), systemImage: "gamecontroller") {
            Task { _ = await app.play.inviteToHostedRoom(chat) }
        }
    }
}
