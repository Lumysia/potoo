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
            GameInfoCard(title: "Players") {
                Stepper(value: $capacity, in: RoomModel.capacities) {
                    Text("Up to \(capacity) players")
                }
                .controllerStepper($capacity, in: RoomModel.capacities, step: 1)
                .padding(DividedRowMetrics.inset)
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

/// Who may enter a friend room, as a choice of two with what the chosen one means under it.
struct RoomAccessPicker: View {
    private static let options: [RoomAccess] = [.allFriends, .inviteOnly]

    @Binding var access: RoomAccess

    var body: some View {
        GameInfoCard(title: "Who Can Join") {
            VStack(alignment: .leading, spacing: 10) {
                Picker("Who Can Join", selection: $access) {
                    ForEach(Self.options, id: \.self) { Self.name(of: $0).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .controllerPicker($access, options: Self.options, title: Text("Who Can Join"), label: Self.name(of:))
                Group {
                    switch access {
                    case .allFriends: Text("All your friends can see and join this room.")
                    case .inviteOnly: Text("Only people you invite or send the link to can join.")
                    }
                }
                .font(.footnote)
                .foregroundStyle(.secondary)
            }
            .padding(DividedRowMetrics.inset)
        }
    }

    private static func name(of access: RoomAccess) -> Text {
        switch access {
        case .allFriends: Text("All Friends")
        case .inviteOnly: Text("Invite Only")
        }
    }
}

/// A room's page as a game lobby: the game and where the room stands, the seats, how others get
/// in, and the room's two actions in a bar that stays in view, Start Game first and the action
/// that ends the room apart from it in red.
struct RoomView: View {
    @State private var model: RoomModel
    let play: PlayModel
    let inGame: Bool
    @State private var isInviting = false
    @State private var profile: PotooInterface.PersonID?
    @State private var asking: ChoiceList?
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
        .navigationTitle(model.state?.isHost == true ? String(localized: "Your Room") : String(localized: "Room"))
        .task { await model.follow() }
        .failureAlert($model.failure)
        .question(asking) { asking = nil }
        .friendProfile($profile)
        .navigationDestination(isPresented: $isInviting) {
            RoomInviteView(model: model)
                .controllerBack()
        }
    }

    private var endTitle: Text {
        model.state?.isHost == true ? Text("Close This Room?") : Text("Leave This Room?")
    }

    /// Asks before the room ends, starting on Cancel so A never ends a room by default.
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
        RoomPage {
            RoomHeader(title: state.spec.title, gameName: state.spec.gameName) {
                RoomStatusLine(status: lobby.status)
            }
            if state.isHost, !state.requests.isEmpty {
                JoinRequestsCard(model: model, requests: state.requests)
            }
            RoomSeatsCard(model: model, state: state, lobby: lobby, inGame: inGame, profile: $profile, isInviting: $isInviting) { asking = $0 }
            if let link = model.link {
                RoomInviteCard(link: link, invite: { isInviting = true }, renew: askForNewLink)
            }
            if state.isHost, let access = model.access {
                RoomAccessPicker(access: Binding(get: { access }, set: { new in Task { await model.setAccess(new) } }))
            }
            if lobby.status.isSettling, let diagnostics = model.diagnostics {
                RoomConnectionCard(state: state, diagnostics: diagnostics, isFlowing: model.silentPairs().isEmpty)
            }
        } actions: {
            RoomActionBar(lobby: lobby, isHost: state.isHost) {
                await play.startHosting(model.id)
            } end: {
                askToEnd()
            }
        }
    }
}
