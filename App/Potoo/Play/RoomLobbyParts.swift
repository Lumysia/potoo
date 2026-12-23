import PotooAppModel
import PotooInterface
import SwiftUI

enum RoomLayout {
    static let readableWidth: CGFloat = 640
    static let seatSide: CGFloat = 56
    #if os(macOS)
    static let primaryWidth: CGFloat? = nil
    #else
    static let primaryWidth: CGFloat? = .infinity
    #endif
}

/// A room page's frame: its boxes in a scrolling column no wider than reads well, and its main
/// actions in a bar at the bottom that stays in view however far the column scrolls.
struct RoomPage<Content: View, Actions: View>: View {
    @ViewBuilder let content: Content
    @ViewBuilder let actions: Actions

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                content
            }
            .padding(20)
            .frame(maxWidth: RoomLayout.readableWidth)
            .frame(maxWidth: .infinity)
        }
        .reportsContentHeight()
        .safeAreaBar(edge: .bottom) {
            actions
                .padding(.horizontal, 20)
                .padding(.vertical, 12)
                .frame(maxWidth: RoomLayout.readableWidth)
                .frame(maxWidth: .infinity)
        }
    }
}

/// The game a room is for, its cover beside its name, and one line under the name.
struct RoomHeader<Line: View>: View {
    let title: TitleID
    let gameName: String
    @ViewBuilder let line: Line

    var body: some View {
        HStack(spacing: 14) {
            TitleArtwork(title: title, cornerRadius: 14)
                .frame(width: 72, height: 72)
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: gameName)
                    .font(.title2.bold())
                    .lineLimit(2)
                line
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
    }
}

/// Where the room stands, in one line with a symbol that says whether it is waiting, settling,
/// ready or playing.
struct RoomStatusLine: View {
    let status: RoomLobby.Status

    var body: some View {
        HStack(spacing: 6) {
            symbol
            words
        }
    }

    @ViewBuilder
    private var symbol: some View {
        switch status {
        case .connecting, .reaching, .findingSession:
            ProgressView().controlSize(.small)
        case .waitingForPlayers:
            Image(systemName: "person.2")
        case .ready:
            Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.success)
        case .playing:
            Image(systemName: "gamecontroller.fill").foregroundStyle(Theme.playing)
        }
    }

    private var words: Text {
        switch status {
        case .connecting: Text("Connecting to the room…")
        case .waitingForPlayers: Text("Waiting for players to join")
        case .ready: Text("Ready to start")
        case .reaching(let names): Text("Connecting to \(names.formatted(.list(type: .and)))…")
        case .findingSession: Text("The game is finding its session…")
        case .playing: Text("Playing")
        }
    }
}

/// The seats as a lobby draws them: each player's picture and name, then the open seats as
/// dashed circles, which invite friends when the host can. The count and the limit sit above.
struct RoomSeatsCard: View {
    let model: RoomModel
    let state: RoomState
    let lobby: RoomLobby
    let inGame: Bool
    @Binding var profile: PotooInterface.PersonID?
    @Binding var isInviting: Bool
    let ask: (ChoiceList) -> Void
    @Environment(AppModel.self) private var app

    var body: some View {
        GameInfoCard(title: "Players") {
            VStack(spacing: 16) {
                HStack {
                    Group {
                        if let capacity = lobby.capacity {
                            Text("\(lobby.players) of \(capacity) players")
                        } else {
                            Text("\(lobby.players) players")
                        }
                    }
                    .foregroundStyle(.secondary)
                        .monospacedDigit()
                    Spacer()
                    if state.isHost, let capacity = Binding(capacity) {
                        Stepper("Player Limit", value: capacity, in: capacities)
                            .labelsHidden()
                            .controllerStepper(capacity, in: capacities, step: 1)
                    }
                }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 84), spacing: 8, alignment: .top)], spacing: 16) {
                    ForEach(lobby.places) { place in
                        switch place {
                        case .taken(let seat, let link): seatView(seat, link: link)
                        case .open: OpenSeat(canInvite: canInvite) { isInviting = true }
                        }
                    }
                }
            }
            .padding(DividedRowMetrics.inset)
        }
    }

    private var capacity: Binding<Int?> {
        Binding(get: { state.capacity }, set: { new in if let new { Task { await model.setCapacity(new) } } })
    }

    private var capacities: ClosedRange<Int> {
        max(RoomModel.capacities.lowerBound, lobby.players)...RoomModel.capacities.upperBound
    }

    private var canInvite: Bool {
        model.access != nil
    }

    @ViewBuilder
    private func seatView(_ seat: Seat, link: RoomDiagnostics.Link?) -> some View {
        let cell = SeatCell(seat: seat, link: link, isHost: seat.person == state.host)
        let opensProfile = !inGame && PersonIconView.isKnown(seat.person, in: app)
        if state.isHost, seat.person != state.host {
            ChoicesMenu(list: seatChoices(seat, opensProfile: opensProfile)) {
                cell
            }
            .bareMenu()
        } else if opensProfile {
            Button {
                profile = seat.person
            } label: {
                cell
            }
            .buttonStyle(.plain)
            .controllerFocus { profile = seat.person }
        } else {
            cell
        }
    }

    /// What the host can do to a seat, each that removes someone asked first.
    private func seatChoices(_ seat: Seat, opensProfile: Bool) -> ChoiceList {
        var choices: [Choice] = []
        if opensProfile {
            choices.append(Choice(id: "profile", title: Text("View Profile"), systemImage: "person.crop.circle") { profile = seat.person })
        }
        choices.append(Choice(id: "remove", title: Text("Remove from Room"), systemImage: "person.badge.minus", role: .destructive) {
            ask(ChoiceList(id: "remove-\(seat.number)", title: Text("Remove \(seat.name) from the Room?"), choices: [
                Choice(id: "remove", title: Text("Remove from Room"), role: .destructive) { Task { await model.remove(seat) } },
            ], startsOnCancel: true))
        })
        if model.isPublic {
            choices.append(Choice(id: "block", title: Text("Block"), systemImage: "hand.raised") {
                ask(ChoiceList(id: "block-\(seat.number)", title: Text("Block \(seat.name)?"), message: Text("They leave the room and can’t join it again."), choices: [
                    Choice(id: "block", title: Text("Block"), role: .destructive) { Task { await model.block(seat) } },
                ], startsOnCancel: true))
            })
        }
        return ChoiceList(id: "seat-\(seat.number)", title: Text(verbatim: seat.name), choices: choices)
    }
}

private struct SeatCell: View {
    let seat: Seat
    let link: RoomDiagnostics.Link?
    let isHost: Bool
    @Environment(AppModel.self) private var app

    var body: some View {
        let own = app.ownDevice(of: seat)
        VStack(spacing: 6) {
            Group {
                if let own {
                    DeviceAvatarView(color: own.color, size: RoomLayout.seatSide)
                } else {
                    PersonIconView(person: seat.person, size: RoomLayout.seatSide)
                }
            }
            .frame(width: RoomLayout.seatSide, height: RoomLayout.seatSide)
            PersonNameText(person: seat.person, fallback: seat.name)
                .font(.subheadline)
                .lineLimit(1)
            Group {
                if isHost {
                    Label("Host", systemImage: "crown.fill")
                } else if let own, !own.isThisDevice {
                    Text(verbatim: own.name)
                } else if let link {
                    LinkRoute(link: link)
                } else {
                    Text(verbatim: " ")
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .lineLimit(1)
        }
        .frame(maxWidth: .infinity)
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }
}

private struct OpenSeat: View {
    let canInvite: Bool
    let invite: () -> Void

    var body: some View {
        if canInvite {
            Button(action: invite) { cell }
                .buttonStyle(.plain)
                .controllerFocus(shape: .circle, action: invite)
        } else {
            cell
        }
    }

    private var cell: some View {
        VStack(spacing: 6) {
            Circle()
                .strokeBorder(.secondary, style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
                .frame(width: RoomLayout.seatSide, height: RoomLayout.seatSide)
                .overlay {
                    if canInvite {
                        Image(systemName: "plus")
                            .font(.title2.weight(.semibold))
                            .foregroundStyle(.tint)
                    }
                }
            Group {
                if canInvite {
                    Text("Invite").foregroundStyle(.tint)
                } else {
                    Text("Open Seat").foregroundStyle(.secondary)
                }
            }
            .font(.subheadline)
            .lineLimit(1)
            Text(verbatim: " ")
                .font(.caption)
                .accessibilityHidden(true)
        }
        .frame(maxWidth: .infinity)
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }
}

/// Strangers asking to enter a public room, each with Deny and Approve.
struct JoinRequestsCard: View {
    let model: RoomModel
    let requests: [JoinRequest]

    var body: some View {
        GameInfoCard(title: "Asking to Join") {
            DividedRows {
                ForEach(requests, id: \.id) { request in
                    HStack {
                        Text("Someone asks to join")
                        Spacer()
                        AsyncButton("Deny", systemImage: "xmark") { await model.deny(request) }
                            .buttonStyle(.bordered)
                            .controllerFocus(shape: .circle)
                        AsyncButton("Approve", systemImage: "checkmark") { await model.approve(request) }
                            .buttonStyle(.borderedProminent)
                            .controllerFocus(shape: .circle)
                    }
                    .labelStyle(.iconOnly)
                    .buttonBorderShape(.circle)
                }
            }
        }
    }
}

/// How this device reaches another seat: straight or through a relay, and how long a round takes.
struct LinkRoute: View {
    let link: RoomDiagnostics.Link

    var body: some View {
        HStack(spacing: 4) {
            switch link.route {
            case .direct: Text("Direct")
            case .relay: Text("Relay")
            }
            if let latency = link.latency {
                Text(latency, format: .units(allowed: [.milliseconds], width: .abbreviated))
                    .monospacedDigit()
            }
        }
    }
}
