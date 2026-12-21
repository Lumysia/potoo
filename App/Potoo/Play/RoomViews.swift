import PotooAppModel
import PotooInterface
import SwiftUI

struct CreateRoomView: View {
    let play: PlayModel
    @Binding var path: [PlayPanelPage]
    @State private var access = RoomAccess.allFriends
    @State private var capacity = 4

    var body: some View {
        SettingsForm {
            RoomAccessPicker(access: $access)
            Section {
                Stepper(value: $capacity, in: RoomModel.capacities) {
                    LabeledContent("Player Limit", value: capacity.formatted())
                }
            }
            Section {
                AsyncButton("Create Room") {
                    if let room = await play.openRoom(access: access, capacity: capacity) { path.show(room) }
                }
            } footer: {
                #if os(iOS)
                Text("The room closes if this device locks or leaves Potoo.")
                #endif
            }
        }
        .busyScope()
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
            case .allFriends: Text("All your friends can see and join this room.")
            case .inviteOnly: Text("Only people you invite or send the link to can join.")
            }
        }
    }
}

struct RoomView: View {
    @State private var model: RoomModel
    let play: PlayModel
    let inGame: Bool
    @State private var isConfirmingNewLink = false
    @State private var profile: PotooInterface.PersonID?
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss

    init(model: RoomModel, play: PlayModel, inGame: Bool = false) {
        _model = State(initialValue: model)
        self.play = play
        self.inGame = inGame
    }

    var body: some View {
        Group {
            if let state = model.state, !state.isClosed {
                SettingsForm {
                    members(state)
                    if state.isHost { hostControls(state) }
                    connection(state)
                    Section {
                        if state.isHost {
                            if !inGame {
                                AsyncButton("Start Game") { await play.startHosting(model.id) }
                                    .bold()
                            }
                            AsyncButton("Close Room", role: .destructive) { await model.leave(); dismiss() }
                        } else {
                            AsyncButton("Leave Room", role: .destructive) { await model.leave(); dismiss() }
                        }
                    }
                }
            } else if model.state?.isClosed == true {
                ContentUnavailableView("Room Closed", systemImage: "door.left.hand.closed")
            } else {
                ProgressView()
            }
        }
        .busyScope()
        .navigationTitle(model.state?.spec.gameName ?? String(localized: "Room"))
        .task { await model.follow() }
        .failureAlert($model.failure)
        .friendProfile($profile)
        .confirmationDialog("Get a New Room Link?", isPresented: $isConfirmingNewLink, titleVisibility: .visible) {
            AsyncButton("Get New Link") { await model.renewLink() }
        } message: {
            Text("The old link and every invitation sent so far stop working. People already in the room stay.")
        }
    }

    private func members(_ state: RoomState) -> some View {
        Section {
            ForEach(state.seats.seats, id: \.number) { seat in
                HStack {
                    Button {
                        profile = seat.person
                    } label: {
                        let own = app.ownDevice(of: seat)
                        Label {
                            HStack(spacing: 4) {
                                PersonNameText(person: seat.person, fallback: seat.name)
                                if let own, !own.isThisDevice {
                                    Text(verbatim: "· \(own.name)").foregroundStyle(.secondary)
                                }
                            }
                        } icon: {
                            if let own {
                                DeviceAvatarView(color: own.color, size: 32)
                            } else {
                                PersonIconView(person: seat.person)
                            }
                        }
                    }
                    .buttonStyle(.plain)
                    .disabled(inGame || !PersonIconView.isKnown(seat.person, in: app))
                    Spacer()
                    if seat.person == state.host {
                        Text("Host").foregroundStyle(.secondary)
                    }
                }
                .rowActions {
                    if state.isHost, seat.person != state.host {
                        AsyncButton("Remove", systemImage: "person.badge.minus", role: .destructive) { await model.remove(seat) }
                        if model.isPublic {
                            AsyncButton("Block", systemImage: "hand.raised") { await model.block(seat) }
                        }
                    }
                }
            }
            ForEach(state.requests, id: \.id) { request in
                HStack {
                    Text("Someone asks to join")
                    Spacer()
                    AsyncButton("Deny") { await model.deny(request) }
                        .buttonStyle(.bordered)
                    AsyncButton("Approve") { await model.approve(request) }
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
                .copyable(link.absoluteString)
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
                ForEach(diagnostics.links, id: \.seat) { link in
                    LabeledContent {
                        LinkRoute(link: link)
                    } label: {
                        Text(verbatim: state.seats.seats.first { $0.number == link.seat }?.name ?? "")
                    }
                }
            } else {
                Text("Checking…").foregroundStyle(.secondary)
            }
        }
    }
}

private struct LinkRoute: View {
    let link: RoomDiagnostics.Link

    var body: some View {
        HStack(spacing: 6) {
            switch link.route {
            case .direct: Text("Direct")
            case .relay: Text("Relay")
            }
            if let latency = link.latency {
                Text(latency, format: .units(allowed: [.milliseconds], width: .abbreviated))
                    .monospacedDigit()
            }
        }
        .foregroundStyle(.secondary)
    }
}

private struct ConnectionRow: View {
    let title: LocalizedStringResource
    let isGood: Bool

    var body: some View {
        LabeledContent {
            Image(systemName: isGood ? "checkmark.circle.fill" : "circle.dashed")
                .foregroundStyle(isGood ? Theme.success : .secondary)
                .accessibilityLabel(isGood ? Text("Yes") : Text("Not Yet"))
        } label: {
            Text(title)
        }
    }
}
