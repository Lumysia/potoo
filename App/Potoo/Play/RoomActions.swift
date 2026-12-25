import PotooAppModel
import PotooBurrow
import PotooInterface
import SwiftUI

struct RoomStartButton: View {
    let lobby: RoomLobby
    let start: () async -> Void

    var body: some View {
        switch lobby.start {
        case .ready, .notYet:
            AsyncButton(action: start) {
                Label("Play", systemImage: "play.fill")
            }
            .buttonStyle(.glassProminent)
            .controlSize(.large)
            .controllerFocus(isDefault: true, shape: .capsule)
            .disabled(lobby.start != .ready)
        case .running:
            EmptyView()
        }
    }
}

struct RoomStartNote: View {
    let lobby: RoomLobby

    var body: some View {
        Group {
            switch lobby.start {
            case .notYet(.connecting): Text("You can start once you’re in the room.")
            case .notYet(.otherGame): Text("Quit the game that’s running to start this one.")
            case .ready where lobby.status == .waitingForPlayers: Text("Friends can still join after the game starts.")
            case .ready, .running: EmptyView()
            }
        }
        .font(.footnote)
    }
}

struct RoomMenu: View {
    let model: RoomModel
    let isHost: Bool
    let invite: () -> Void
    let renew: () -> Void
    let end: () -> Void

    var body: some View {
        Menu {
            if let link = model.link {
                Section {
                    Button("Invite Friends", systemImage: "person.badge.plus", action: invite)
                    ShareLink(item: link) {
                        Label("Share Room Link", systemImage: "square.and.arrow.up")
                    }
                    Button("Get New Link", systemImage: "arrow.clockwise", action: renew)
                }
            }
            if let access = model.access {
                Picker("Who Can Join", selection: Binding(get: { access }, set: { new in Task { await model.setAccess(new) } })) {
                    ForEach(RoomAccessPicker.options, id: \.self) { RoomAccessPicker.name(of: $0).tag($0) }
                }
                .pickerStyle(.inline)
            }
            Section {
                Button(role: .destructive, action: end) { endLabel }
            }
        } label: {
            Label("More", systemImage: "ellipsis")
        }
        .controllerOpens(choices, isInBar: true, shape: .circle)
    }

    @ViewBuilder
    private var endLabel: some View {
        if isHost {
            Label("Close Room", systemImage: "xmark.circle")
        } else {
            Label("Leave Room", systemImage: "rectangle.portrait.and.arrow.right")
        }
    }

    private var choices: ChoiceList {
        var sections: [[Choice]] = []
        if model.link != nil {
            sections.append([
                Choice(id: "invite", title: Text("Invite Friends"), systemImage: "person.badge.plus", perform: invite),
                Choice(id: "renew", title: Text("Get New Link"), systemImage: "arrow.clockwise", perform: renew),
            ])
        }
        if let access = model.access {
            sections.append(RoomAccessPicker.options.map { option in
                Choice(id: "access-\(option)", title: RoomAccessPicker.name(of: option), isChecked: option == access) {
                    Task { await model.setAccess(option) }
                }
            })
        }
        sections.append([
            Choice(id: "end", title: isHost ? Text("Close Room") : Text("Leave Room"), systemImage: isHost ? "xmark.circle" : "rectangle.portrait.and.arrow.right", role: .destructive, perform: end),
        ])
        return ChoiceList(id: "room-\(model.id)", title: Text("More"), sections: sections)
    }
}

struct RoomConnectionCard: View {
    let state: RoomState
    let diagnostics: RoomDiagnostics
    let isFlowing: Bool

    var body: some View {
        Section("Connection") {
            ConnectionRow(title: "In the Room", isGood: diagnostics.entered)
            if let matched = diagnostics.matched {
                ConnectionRow(title: "Game Found Its Session", isGood: matched)
            }
            if state.seats.seats.count > 1 {
                ConnectionRow(title: "Data Flowing Both Ways", isGood: isFlowing)
            }
            ForEach(diagnostics.links, id: \.seat) { link in
                LabeledContent {
                    LinkRoute(link: link)
                } label: {
                    Text(verbatim: state.seats.seat(link.seat)?.name ?? "")
                }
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
                .foregroundStyle(isGood ? Theme.success : .secondary)
                .accessibilityLabel(isGood ? Text("Yes") : Text("Not Yet"))
        } label: {
            Text(title)
        }
    }
}

struct RoomInviteView: View {
    let model: RoomModel
    @Environment(AppModel.self) private var app

    var body: some View {
        Group {
            if let burrow = app.identity.burrow {
                RoomInviteList(model: model, friends: app.friends(on: burrow))
            } else {
                ContentUnavailableView("No Friends Yet", systemImage: "person.2")
            }
        }
        .navigationTitle("Invite Friends")
        .followsGlass()
    }
}

private struct RoomInviteList: View {
    let model: RoomModel
    @State var friends: FriendsModel

    var body: some View {
        List {
            Group {
                if let link = model.link {
                    Section {
                        ShareLink(item: link) {
                            Label("Share Room Link", systemImage: "square.and.arrow.up")
                        }
                        .copyable(link.absoluteString)
                    }
                }
                ForEach(friends.sections) { section in
                    Section(section.status.title) {
                        ForEach(section.rows) { row in
                            FriendRowContent(row: row) {
                                accessory(PersonRef(row.person.id))
                            }
                        }
                    }
                }
            }
            .listRowBackground(Color.clear)
        }
        .listStyle(.plain)
        .reportsContentHeight()
        .overlay {
            if friends.sections.isEmpty {
                ContentUnavailableView("No Friends Yet", systemImage: "person.2")
            }
        }
        .task { await friends.follow() }
    }

    @ViewBuilder
    private func accessory(_ person: PersonRef) -> some View {
        if model.invited.contains(person) {
            Text("Invited")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        } else if model.canInvite(person) {
            AsyncButton("Invite") { await model.invite(person) }
                .secondaryButton()
                .buttonBorderShape(.capsule)
        } else {
            Text("In the Room")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
    }
}
