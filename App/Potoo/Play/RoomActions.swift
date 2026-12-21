import PotooAppModel
import PotooInterface
import SwiftUI

/// The room's two actions. Start Game is the one prominent button, with a line under it when it
/// can't be pressed yet; the action that ends the room is red, with its own symbol, apart from
/// it: under it on iPhone and iPad, at the other end of the bar on a Mac, where a sheet's
/// default button sits at the trailing end.
struct RoomActionBar: View {
    let lobby: RoomLobby
    let isHost: Bool
    let start: () async -> Void
    let end: () -> Void

    var body: some View {
        #if os(macOS)
        HStack(spacing: 12) {
            endButton
            Spacer(minLength: 12)
            note
                .multilineTextAlignment(.trailing)
            startButton
        }
        #else
        VStack(spacing: 10) {
            startButton
            note
                .multilineTextAlignment(.center)
            endButton
        }
        #endif
    }

    @ViewBuilder
    private var startButton: some View {
        switch lobby.start {
        case .ready, .notYet:
            AsyncButton(action: start) {
                Label("Start Game", systemImage: "play.fill")
                    .frame(maxWidth: RoomLayout.primaryWidth)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .defaultButton()
            .controllerFocus(RoomFocus.start, isDefault: true, shape: .capsule)
            .disabled(lobby.start != .ready)
        case .hostStarts, .running:
            EmptyView()
        }
    }

    @ViewBuilder
    private var note: some View {
        Group {
            switch lobby.start {
            case .notYet(.connecting): Text("You can start once you’re in the room.")
            case .notYet(.otherGame): Text("Quit the game that’s running to start this one.")
            case .ready where lobby.status == .waitingForPlayers: Text("Friends can still join after the game starts.")
            case .ready, .hostStarts, .running: EmptyView()
            }
        }
        .font(.footnote)
        .foregroundStyle(.secondary)
    }

    private var endButton: some View {
        Button(role: .destructive, action: end) {
            Group {
                if isHost {
                    Label("Close Room", systemImage: "xmark.circle")
                } else {
                    Label("Leave Room", systemImage: "rectangle.portrait.and.arrow.right")
                }
            }
            .frame(maxWidth: RoomLayout.primaryWidth)
        }
        .buttonStyle(.bordered)
        .tint(Theme.destructive)
        .controllerFocus(RoomFocus.end, shape: .capsule, action: end)
    }
}

/// The lobby's own stops for a controller.
enum RoomFocus: Hashable {
    case start
    case end
    case invite
    case renew
    case deny(UUID)
    case approve(UUID)
}

/// How the host of a friend room brings people in: friends from a list, or anyone with the link.
struct RoomInviteCard: View {
    let link: URL
    let invite: () -> Void
    let renew: () -> Void

    var body: some View {
        GameInfoCard(title: "Invite") {
            VStack(alignment: .leading, spacing: 10) {
                EqualWidthStack {
                    Button(action: invite) {
                        Label("Invite Friends", systemImage: "person.badge.plus")
                            .frame(maxWidth: .infinity)
                    }
                    .controllerFocus(RoomFocus.invite, shape: .capsule, action: invite)
                    ShareLink(item: link) {
                        Label("Share Room Link", systemImage: "square.and.arrow.up")
                            .frame(maxWidth: .infinity)
                    }
                    .copyable(link.absoluteString)
                }
                .buttonStyle(.bordered)
                .controlSize(.large)
                .labelStyle(.titleAndIcon)
                Button("Get New Link", systemImage: "arrow.clockwise", action: renew)
                    .buttonStyle(.borderless)
                    .controllerFocus(RoomFocus.renew, shape: .rounded(6), action: renew)
                    .font(.footnote)
            }
            .padding(DividedRowMetrics.inset)
        }
    }
}

/// The room's connection step by step, shown while something is still settling.
struct RoomConnectionCard: View {
    let state: RoomState
    let diagnostics: RoomDiagnostics
    let isFlowing: Bool

    var body: some View {
        GameInfoCard(title: "Connection") {
            DividedRows {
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
            .labeledContentStyle(SpreadLabeledContentStyle())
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

/// Friends to invite into the room this device hosts, each with Invite, and the room's link to
/// share with anyone else.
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
                                accessory(PotooInterface.PersonID(row.person.id.description))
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
    private func accessory(_ person: PotooInterface.PersonID) -> some View {
        if model.invited.contains(person) {
            Text("Invited")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        } else if model.canInvite(person) {
            AsyncButton("Invite") { await model.invite(person) }
                .buttonStyle(.bordered)
                .buttonBorderShape(.capsule)
        } else {
            Text("In the Room")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
    }
}
