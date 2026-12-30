import BurrowCore
import PotooAppModel
import PotooBurrow
import PotooInterface
import SwiftUI

enum RoomLayout {
    static let readableWidth: CGFloat = 640
    static let seatSide: CGFloat = 56
    static let chatEnd = "room-chat"
    #if os(macOS)
    static let primaryWidth: CGFloat? = nil
    #else
    static let primaryWidth: CGFloat? = .infinity
    #endif
}

struct RoomPage<Content: View, Actions: View>: View {
    @ViewBuilder let content: Content
    @ViewBuilder let actions: Actions

    var body: some View {
        SettingsForm { content }
        .safeAreaBar(edge: .bottom) {
            actions
                .padding(.horizontal, 20)
                .padding(.vertical, 12)
                .frame(maxWidth: RoomLayout.readableWidth)
                .frame(maxWidth: .infinity)
        }
    }
}

struct RoomHeader<Line: View, Accessory: View>: View {
    let title: TitleID
    let gameName: String
    @ViewBuilder let line: Line
    @ViewBuilder let accessory: Accessory

    var body: some View {
        Section {
            row
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())
        }
    }

    private var row: some View {
        HStack(alignment: .top, spacing: 14) {
            TitleArtwork(title: title, cornerRadius: 14)
                .frame(width: 72, height: 72)
            VStack(alignment: .leading, spacing: 4) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: gameName)
                        .font(.title2.bold())
                        .lineLimit(3)
                        .fixedSize(horizontal: false, vertical: true)
                    line
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .accessibilityElement(children: .combine)
                accessory
                    .padding(.top, 6)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

extension RoomHeader where Accessory == EmptyView {
    init(title: TitleID, gameName: String, @ViewBuilder line: () -> Line) {
        self.init(title: title, gameName: gameName, line: line) { EmptyView() }
    }
}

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

/// The voice of the room: who is in it and the way in, or this device's own controls.
struct RoomVoiceRow: View {
    let calls: CallModel
    let state: RoomState
    @Environment(AppModel.self) private var app

    var body: some View {
        HStack(spacing: 12) {
            Label("Voice", systemImage: "waveform")
            Spacer(minLength: 0)
            if calls.call?.place == .room(state.id) {
                CallControls(calls: calls)
            } else {
                if !names.isEmpty {
                    Text(verbatim: names.formatted(.list(type: .and, width: .narrow)))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                AsyncButton("Join") { await calls.join(.room(state.id)) }
                    .buttonStyle(.borderedProminent)
                    .buttonBorderShape(.capsule)
                    .tint(Theme.success)
                    .fontWeight(.semibold)
                    .controllerFocus(shape: .capsule)
                    .accessibilityLabel(Text("Join Voice"))
            }
        }
        .animation(.smooth(duration: 0.25), value: calls.call?.place)
    }

    private var names: [String] {
        state.seats.seats.filter { state.talkers.contains($0.number) && $0.number != state.seat }
            .map { PersonNameText.name(of: $0.person, fallback: $0.name, in: app) }
    }
}

struct RoomSeatsCard: View {
    let model: RoomModel
    let state: RoomState
    let lobby: RoomLobby
    let inGame: Bool
    @Binding var profile: PersonRef?
    @Binding var isInviting: Bool
    let ask: (ChoiceList) -> Void
    @Environment(AppModel.self) private var app
    @Environment(\.report) private var report

    var body: some View {
        Section("Players") {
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
                        case .open: OpenSeat()
                        }
                    }
                }
                if canInvite, hasOpenSeat {
                    Button {
                        isInviting = true
                    } label: {
                        Label("Invite Friends", systemImage: "person.badge.plus")
                            .frame(maxWidth: RoomLayout.primaryWidth)
                    }
                    .secondaryButton()
                    .controlSize(.large)
                    .controllerFocus(shape: .capsule) { isInviting = true }
                }
            }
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

    private var hasOpenSeat: Bool {
        lobby.capacity.map { lobby.players < $0 } == true
    }

    @ViewBuilder
    private func seatView(_ seat: Seat, link: RoomDiagnostics.Link?) -> some View {
        let voice = voice(of: seat)
        let cell = SeatCell(seat: seat, link: link, isHost: seat.person == state.host, voice: voice, isTalking: voice.map { app.calls?.isTalking($0.peer) == true } ?? false)
        let opensProfile = !inGame && PersonIconView.isKnown(seat.person, in: app)
        if isManaged(seat) || reporting(seat) != nil {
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
            .buttonStyle(.wholeArea)
            .controllerFocus { profile = seat.person }
        } else {
            cell
        }
    }

    /// The seat in the room's voice, while this device is in it too.
    private func voice(of seat: Seat) -> VoicePerson? {
        guard let calls = app.calls, calls.call?.place == .room(state.id) else { return nil }
        return calls.company.people.first { DeviceRef($0.peer.device) == seat.device }
    }

    private func isManaged(_ seat: Seat) -> Bool { state.isHost && seat.person != state.host }

    private func reporting(_ seat: Seat) -> ReportAction? {
        let own = state.isHost ? state.host : state.seat.flatMap { state.seats.seat($0)?.person }
        return seat.person == own || app.ownDevice(of: seat) != nil ? nil : report
    }

    private func seatChoices(_ seat: Seat, opensProfile: Bool) -> ChoiceList {
        var choices: [Choice] = []
        if opensProfile {
            choices.append(Choice(id: "profile", title: Text("View Profile"), systemImage: "person.crop.circle") { profile = seat.person })
        }
        if let report = reporting(seat) {
            choices.append(.report(ReportedItem(person: seat.person, name: seat.name), with: report))
        }
        guard isManaged(seat) else { return ChoiceList(id: "seat-\(seat.number)", title: Text(verbatim: seat.name), choices: choices) }
        if let voice = voice(of: seat) {
            choices.append(Choice(id: "silence", title: voice.isSilenced ? Text("Allow to Speak") : Text("Silence for Everyone"), systemImage: voice.isSilenced ? "mic" : "mic.slash") {
                Task { await model.silence(seat, !voice.isSilenced) }
            })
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
    let voice: VoicePerson?
    let isTalking: Bool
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
            .voiceMarks(size: RoomLayout.seatSide, isTalking: isTalking, isMuted: voice.map { $0.isMuted || $0.isSilenced } ?? false)
            PersonNameText(person: seat.person, fallback: seat.name)
                .font(.subheadline)
                .lineLimit(1)
            Group {
                if isHost {
                    HStack(spacing: 3) {
                        Image(systemName: "crown.fill")
                        Text("Host")
                    }
                    .accessibilityElement(children: .combine)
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
    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: "person.crop.circle.dashed")
                .resizable()
                .scaledToFit()
                .fontWeight(.ultraLight)
                .foregroundStyle(.tertiary)
                .frame(width: RoomLayout.seatSide, height: RoomLayout.seatSide)
            Text("Open Seat")
                .font(.subheadline)
                .foregroundStyle(.secondary)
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

struct JoinRequestsCard: View {
    let model: RoomModel
    let requests: [PotooInterface.JoinRequest]

    var body: some View {
        Section("Asking to Join") {
            ForEach(requests, id: \.id) { request in
                HStack {
                    Text("Someone asks to join")
                    Spacer()
                    AsyncButton("Deny", systemImage: "xmark") { await model.deny(request) }
                        .secondaryButton()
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
