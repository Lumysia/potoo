import PotooAppModel
import PotooInterface
import SwiftUI

struct CreateRoomView: View {
    let play: PlayModel
    @Binding var path: [PlayPanelPage]
    @State private var access = RoomAccess.allFriends
    @State private var capacity = 4

    var body: some View {
        RoomPage {
            if let panel = play.panel {
                RoomHeader(title: panel.title, gameName: panel.name) {
                    Label("New Room", systemImage: "door.left.hand.open")
                }
            }
            Section("Players") {
                Stepper(value: $capacity, in: RoomModel.capacities) {
                    Text("Up to \(capacity) players")
                }
                .controllerStepper($capacity, in: RoomModel.capacities, step: 1)
            }
            RoomAccessPicker(access: $access)
        } actions: {
            VStack(spacing: 8) {
                AsyncButton {
                    if let room = await play.openRoom(access: access, capacity: capacity) { path.show(room) }
                } label: {
                    Label("Create Room", systemImage: "plus")
                        .frame(maxWidth: RoomLayout.primaryWidth)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .defaultButton()
                #if os(iOS)
                Text("The room closes if this device locks or leaves Potoo.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                #endif
            }
        }
        .busyScope()
        .navigationTitle("Create Room")
    }
}

struct RoomAccessPicker: View {
    static let options: [RoomAccess] = [.allFriends, .inviteOnly]

    @Binding var access: RoomAccess

    var body: some View {
        Section {
            Picker("Who Can Join", selection: $access) {
                ForEach(Self.options, id: \.self) { Self.name(of: $0).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .controllerPicker($access, options: Self.options, title: Text("Who Can Join"), label: Self.name(of:))
        } header: {
            Text("Who Can Join")
        } footer: {
            switch access {
            case .allFriends: Text("All your friends can see and join this room.")
            case .inviteOnly: Text("Only people you invite or send the link to can join.")
            }
        }
    }

    static func name(of access: RoomAccess) -> Text {
        switch access {
        case .allFriends: Text("All Friends")
        case .inviteOnly: Text("Invite Only")
        }
    }
}

struct RoomView: View {
    @State private var model: RoomModel
    let play: PlayModel
    let inGame: Bool
    @State private var isInviting = false
    @State private var isTalking = false
    @State private var profile: PersonRef?
    @State private var asking: ChoiceList?
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss

    init(model: RoomModel, play: PlayModel, inGame: Bool = false) {
        _model = State(initialValue: model)
        self.play = play
        self.inGame = inGame
    }

    var body: some View {
        Group {
            if let state = model.state, !state.isClosed, let lobby = model.lobby {
                lobbyPage(state, lobby)
            } else if model.state?.isClosed == true {
                ContentUnavailableView("Room Closed", systemImage: "door.left.hand.closed")
            } else {
                ProgressView()
            }
        }
        .busyScope()
        .navigationTitle(title)
        .roomSubtitle(model.access.map(RoomAccessPicker.name(of:)))
        .toolbar {
            if model.state?.isClosed == false, model.link != nil || model.access != nil {
                ToolbarItem(placement: .primaryAction) {
                    RoomMenu(model: model, invite: { isInviting = true }, renew: askForNewLink)
                }
            }
        }
        .task { await model.follow() }
        .failureAlert($model.failure)
        .question(asking) { asking = nil }
        .friendProfile($profile)
        .navigationDestination(isPresented: $isInviting) {
            RoomInviteView(model: model)
                .controllerBack()
        }
        .navigationDestination(isPresented: $isTalking) {
            if let calls = app.calls, let burrow = app.identity.burrow {
                let page = CallView(calls: calls, friends: app.friends(on: burrow))
                #if os(iOS)
                if inGame { page.onGlassPage().controllerBack() } else { page.controllerBack() }
                #else
                page.controllerBack()
                #endif
            }
        }
    }

    private var title: String {
        guard let state = model.state else { return String(localized: "Room") }
        if state.isHost { return String(localized: "Your Room") }
        let host = PersonNameText.name(of: state.host, fallback: state.seats.seats.first { $0.person == state.host }?.name ?? "", in: app)
        return String(localized: "\(host)’s Room")
    }

    private var chat: RoomChatModel? {
        play.chat.flatMap { $0.room == model.id ? $0 : nil }
    }

    private var endTitle: Text {
        model.state?.isHost == true ? Text("Close This Room?") : Text("Leave This Room?")
    }

    private func askToEnd() {
        let isHost = model.state?.isHost == true
        let leave = Choice(id: "end", title: isHost ? Text("Close Room") : Text("Leave Room"), role: .destructive) {
            Task {
                await model.leave()
                dismiss()
            }
        }
        asking = ChoiceList(id: "end", title: endTitle, message: isHost ? Text("Everyone leaves the room, and its link and invitations stop working.") : nil, choices: [leave], startsOnCancel: true)
    }

    private func askForNewLink() {
        let renew = Choice(id: "renew", title: Text("Get New Link")) { Task { await model.renewLink() } }
        asking = ChoiceList(id: "renew", title: Text("Get a New Room Link?"), message: Text("The old link and every invitation sent so far stop working. People already in the room stay."), choices: [renew], startsOnCancel: true)
    }

    private func lobbyPage(_ state: RoomState, _ lobby: RoomLobby) -> some View {
        ScrollViewReader { reader in
            SettingsForm {
                RoomHeader(title: state.title, gameName: state.gameName) {
                    RoomStatusLine(status: lobby.status)
                    RoomStartNote(lobby: lobby)
                } accessory: {
                    RoomStartButton(lobby: lobby) {
                        await play.start(in: model.id)
                    }
                }
                if let requests = state.hosting?.requests, !requests.isEmpty {
                    JoinRequestsCard(model: model, requests: requests)
                }
                RoomSeatsCard(model: model, state: state, lobby: lobby, inGame: inGame, profile: $profile, isInviting: $isInviting) { asking = $0 }
                if lobby.status.isSettling, let diagnostics = model.diagnostics {
                    RoomConnectionCard(state: state, diagnostics: diagnostics, isFlowing: model.silentPairs().isEmpty)
                }
                if let calls = app.calls, state.kind == .friends {
                    Section {
                        Button("Voice call", systemImage: "phone") {
                            isTalking = true
                            Task { await calls.join(.room(model.id)) }
                        }
                    }
                }
                Section {
                    RoomEndButton(isHost: state.isHost, end: askToEnd)
                }
                if let chat {
                    Section {
                        RoomChatLines(chat: chat)
                            .listRowBackground(Color.clear)
                            .listRowInsets(EdgeInsets())
                            .id(RoomLayout.chatEnd)
                    }
                }
            }
            .onChange(of: chat?.lines.last?.id) {
                withAnimation(.smooth) { reader.scrollTo(RoomLayout.chatEnd, anchor: .bottom) }
            }
        }
        .safeAreaBar(edge: .bottom) {
            if let chat {
                RoomChatComposer(chat: chat)
                    .frame(maxWidth: RoomLayout.readableWidth)
                    .frame(maxWidth: .infinity)
            }
        }
    }
}

private extension View {
    @ViewBuilder
    func roomSubtitle(_ subtitle: Text?) -> some View {
        if let subtitle {
            navigationSubtitle(subtitle)
        } else {
            self
        }
    }
}
