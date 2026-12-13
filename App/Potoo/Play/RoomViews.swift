import PotooAppModel
import PotooInterface
import SwiftUI

struct CreateRoomView: View {
    let play: PlayModel
    @Binding var path: [PlayPanelPage]
    @State private var access = RoomAccess.allFriends
    @State private var capacity = 4
    @State private var isCreating = false

    var body: some View {
        Form {
            RoomAccessPicker(access: $access)
            Section {
                Stepper(value: $capacity, in: RoomModel.capacities) {
                    LabeledContent("Player Limit", value: capacity.formatted())
                }
            }
            Section {
                Button("Create Room") {
                    isCreating = true
                    Task {
                        if let room = await play.openRoom(access: access, capacity: capacity) {
                            path.append(.room(room))
                        }
                        isCreating = false
                    }
                }
                .disabled(isCreating)
            } footer: {
                #if os(iOS)
                Text("Keep Potoo open while you host: the room closes if this device locks or switches apps. A Mac is the steadiest host for long sessions.")
                #endif
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Create Room")
    }
}

struct RoomAccessPicker: View {
    @Binding var access: RoomAccess

    var body: some View {
        Section {
            Picker("Who Can Join", selection: $access) {
                Text("All Friends").tag(RoomAccess.allFriends)
                Text("Invite Only").tag(RoomAccess.inviteOnly)
            }
            .pickerStyle(.inline)
            .labelsHidden()
        } header: {
            Text("Who Can Join")
        } footer: {
            switch access {
            case .allFriends: Text("All your friends can see this room and join with one tap. You can still invite people by name.")
            case .inviteOnly: Text("Only people you invite or send the link to can join.")
            }
        }
    }
}

struct RoomView: View {
    @State private var model: RoomModel
    let play: PlayModel
    @State private var isConfirmingNewLink = false

    init(model: RoomModel, play: PlayModel) {
        _model = State(initialValue: model)
        self.play = play
    }

    var body: some View {
        Group {
            if let state = model.state, !state.isClosed {
                List {
                    members(state)
                    if state.isHost { hostControls(state) }
                    connection(state)
                    Section {
                        if state.isHost {
                            Button("Start Game") { Task { await play.startHosting(model.id) } }
                                .bold()
                            Button("Close Room", role: .destructive) { Task { await model.leave() } }
                        } else {
                            Button("Leave Room", role: .destructive) { Task { await model.leave() } }
                        }
                    }
                }
            } else if model.state?.isClosed == true {
                ContentUnavailableView("Room Closed", systemImage: "door.left.hand.closed")
            } else {
                ProgressView()
            }
        }
        .navigationTitle(model.state?.spec.gameName ?? String(localized: "Room"))
        .task { await model.follow() }
        .failureAlert($model.failure)
        .confirmationDialog("Get a New Room Link?", isPresented: $isConfirmingNewLink, titleVisibility: .visible) {
            Button("Get New Link") { Task { await model.renewLink() } }
        } message: {
            Text("The old link and every invitation sent so far stop working. People already in the room stay.")
        }
    }

    private func members(_ state: RoomState) -> some View {
        Section {
            ForEach(state.seats.seats, id: \.number) { seat in
                HStack {
                    Label(seat.person.rawValue, systemImage: "person.crop.circle")
                    Spacer()
                    if seat.person == state.host {
                        Text("Host").foregroundStyle(.secondary)
                    }
                }
                .swipeActions {
                    if state.isHost, seat.person != state.host {
                        Button("Remove", role: .destructive) { Task { await model.remove(seat) } }
                        if model.isPublic {
                            Button("Block") { Task { await model.block(seat) } }
                        }
                    }
                }
            }
            ForEach(state.requests, id: \.id) { request in
                HStack {
                    Text("Someone asks to join")
                    Spacer()
                    Button("Deny") { Task { await model.deny(request) } }
                        .buttonStyle(.bordered)
                    Button("Approve") { Task { await model.approve(request) } }
                        .buttonStyle(.borderedProminent)
                }
            }
        } header: {
            Text("Players \(state.seats.seats.count) of \(state.spec.capacity)")
        }
    }

    @ViewBuilder
    private func hostControls(_ state: RoomState) -> some View {
        if let access = model.access {
            RoomAccessPicker(access: Binding(get: { access }, set: { new in Task { await model.setAccess(new) } }))
        }
        Section {
            Stepper(value: Binding(get: { state.spec.capacity }, set: { new in Task { await model.setCapacity(new) } }), in: max(RoomModel.capacities.lowerBound, state.seats.seats.count)...RoomModel.capacities.upperBound) {
                LabeledContent("Player Limit", value: state.spec.capacity.formatted())
            }
            if let link = model.link {
                ShareLink(item: link) {
                    Label("Share Room Link", systemImage: "square.and.arrow.up")
                }
                Button("Get New Link") { isConfirmingNewLink = true }
            }
        }
    }

    private func connection(_ state: RoomState) -> some View {
        Section("Connection") {
            if let diagnostics = model.diagnostics {
                ConnectionRow(title: "In the Room", isGood: diagnostics.entered)
                if let matched = diagnostics.matched {
                    ConnectionRow(title: "Game Found Its Session", isGood: matched)
                }
                if state.seats.seats.count > 1 {
                    ConnectionRow(title: "Data Flowing Both Ways", isGood: model.silentPairs().isEmpty)
                }
            } else {
                Text("Checking…").foregroundStyle(.secondary)
            }
        }
    }
}

private struct ConnectionRow: View {
    let title: LocalizedStringResource
    let isGood: Bool

    var body: some View {
        LabeledContent {
            Image(systemName: isGood ? "checkmark.circle.fill" : "circle.dashed")
                .foregroundStyle(isGood ? .green : .secondary)
                .accessibilityLabel(isGood ? Text("Yes") : Text("Not Yet"))
        } label: {
            Text(title)
        }
    }
}
