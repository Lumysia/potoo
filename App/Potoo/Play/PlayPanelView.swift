import PotooAppModel
import PotooInterface
import SwiftUI

struct PlayPanelView: View {
    let panel: PlayModel.Panel
    let play: PlayModel
    @State private var path: [PlayPanelPage]

    init(panel: PlayModel.Panel, play: PlayModel) {
        self.panel = panel
        self.play = play
        let opening: [PlayPanelPage] = switch panel.opening {
        case .choices: []
        case .together: [.together]
        case .room(let room): [.room(room)]
        }
        _path = State(initialValue: opening)
    }

    var body: some View {
        NavigationStack(path: $path) {
            SettingsForm {
                Section {
                    EqualWidthStack {
                        Button {
                            path.append(.together)
                        } label: {
                            Label("Play Together", systemImage: "person.2.fill")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .controllerFocus(PlayPanelFocus.together, isDefault: true, shape: .capsule) { path.append(.together) }
                        AsyncButton {
                            await play.playOffline()
                        } label: {
                            Label("Play Offline", systemImage: "airplane")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                        .controllerFocus(PlayPanelFocus.offline, shape: .capsule)
                    }
                    .labelStyle(.titleAndIcon)
                    .controlSize(.large)
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
                }
                if let room = play.hostedRoom {
                    Section {
                        HostedRoomLink(room: room, path: $path)
                    }
                }
                if !play.friendRooms.isEmpty {
                    Section("Friends’ Rooms") {
                        FriendRoomRows(play: play)
                    }
                }
            }
            .task { await play.followPanel() }
            .navigationTitle(panel.name)
            .toolbarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { play.closePanel() }
                        .controllerFocus(PlayPanelFocus.cancel, isInBar: true, shape: .capsule) { play.closePanel() }
                }
            }
            .controllerFocusGroup()
            .navigationDestination(for: PlayPanelPage.self) { page in
                Group {
                    switch page {
                    case .together: PlayTogetherView(panel: panel, play: play, path: $path)
                    case .createRoom: CreateRoomView(play: play, path: $path)
                    case .room(let id): RoomView(model: play.room(id), play: play)
                    case .joinWithLink: JoinWithLinkView(play: play)
                    case .friendRooms: FriendRoomsView(play: play)
                    case .publicRooms: PublicRoomsView(play: play, path: $path)
                    case .publicConsent(let purpose): PublicConsentView(play: play, purpose: purpose, path: $path)
                    }
                }
                .toolbarTitleDisplayMode(.inline)
                .controllerBack()
            }
        }
        .opacity(play.launching == nil ? 1 : 0)
        .disabled(play.launching != nil)
        .accessibilityHidden(play.launching != nil)
        .overlay {
            if play.launching != nil {
                VStack(spacing: 16) {
                    ProgressView()
                    Text(play.prompts.current == nil ? "Starting the game…" : "Waiting for your answer…")
                        .foregroundStyle(.secondary)
                    Button("Cancel") { play.cancelLaunch() }
                        .buttonStyle(.bordered)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .controllerCommands(isEnabled: play.launching != nil) { command in
            guard command == .back else { return false }
            play.cancelLaunch()
            return true
        }
        .launchFeedback(play, inFront: true)
        .alert(
            "You Already Have a Room Open",
            isPresented: Binding(get: { play.roomInTheWay != nil }, set: { if !$0 { play.roomInTheWay = nil } }),
            presenting: play.roomInTheWay
        ) { room in
            Button("Show Room") { path.show(room.id) }
            Button("Close Room", role: .destructive) { Task { await play.closeHostedRoom(room.id) } }
            Button("Cancel", role: .cancel) {}
        } message: { room in
            Text("Your room for \(room.spec.gameName) is still open. Close it before you create another one.")
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }
}

/// The Play panel's own stops for a controller, beside its pages' links.
private enum PlayPanelFocus: Hashable {
    case together
    case offline
    case hosted
    case identity
    case cancel
}

enum PlayPanelPage: Hashable {
    case together
    case createRoom
    case room(RoomID)
    case joinWithLink
    case friendRooms
    case publicRooms
    case publicConsent(PublicConsentView.Purpose)
}

extension [PlayPanelPage] {
    /// Shows a room in place of the form that opened it, so going back from the room never
    /// lands on a form that can't open another one while this room is open.
    mutating func show(_ room: RoomID) {
        removeAll { $0 == .createRoom || $0 == .publicConsent(.create) || $0 == .room(room) }
        append(.room(room))
    }
}

/// The room this device hosts, wherever a new one would be created.
struct HostedRoomLink: View {
    let room: RoomState
    @Binding var path: [PlayPanelPage]

    var body: some View {
        NavigationLink(value: PlayPanelPage.room(room.id)) {
            Label {
                VStack(alignment: .leading, spacing: 2) {
                    if room.kind == .public {
                        Text("Your Public Room")
                    } else {
                        Text("Your Room")
                    }
                    Text(verbatim: room.spec.gameName)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            } icon: {
                Image(systemName: room.kind == .public ? "globe" : "door.left.hand.open")
            }
        }
        .controllerFocus(PlayPanelFocus.hosted) { path.append(.room(room.id)) }
    }
}

private struct PlayTogetherView: View {
    let panel: PlayModel.Panel
    let play: PlayModel
    @Binding var path: [PlayPanelPage]
    @Environment(AppModel.self) private var app

    var body: some View {
        SettingsForm {
            if !app.services.isAvailable(.rooms) {
                Section {
                    Text("Playing together arrives in a later version of Potoo.")
                }
            } else if case .unavailable(let reason) = panel.options.together {
                Section {
                    Text(reason.message)
                    if reason.code == Reason.noOnlineIdentity.code {
                        Button("Set Up Online Identity", action: setUpIdentity)
                            .controllerFocus(PlayPanelFocus.identity, action: setUpIdentity)
                    }
                }
            } else {
                Section {
                    if let room = play.hostedRoom {
                        HostedRoomLink(room: room, path: $path)
                    } else {
                        link(.createRoom) { Label("Create Room", systemImage: "plus.circle") }
                    }
                    link(.friendRooms) { Label("Friends’ Rooms", systemImage: "person.2") }
                    link(.publicRooms) { Label("Public Rooms", systemImage: "globe") }
                }
                Section {
                    link(.joinWithLink) { Label("Join with Link", systemImage: "link") }
                }
            }
        }
        .controllerFocusGroup()
        .navigationTitle("Play Together")
    }

    private func link(_ page: PlayPanelPage, @ViewBuilder label: () -> some View) -> some View {
        NavigationLink(value: page, label: label)
            .controllerFocus(page) { path.append(page) }
    }

    private func setUpIdentity() {
        play.closePanel()
        app.identity.begin(resuming: .play(panel.title))
    }
}

private struct JoinWithLinkView: View {
    let play: PlayModel
    @State private var text = ""
    @State private var problem: Reason?

    var body: some View {
        SettingsForm {
            Section {
                TextField("Room Link", text: $text, prompt: Text(verbatim: "potoo://join/…"))
                    .textContentType(.URL)
                    .autocorrectionDisabled()
                    #if os(iOS)
                    .textInputAutocapitalization(.never)
                    .keyboardType(.URL)
                    #endif
                    .onSubmit { Task { await join() } }
                    .disabledWhileBusy()
                PasteButton(payloadType: URL.self) { urls in
                    if let url = urls.first { text = url.absoluteString }
                }
            } footer: {
                if let problem {
                    Text(problem.message).foregroundStyle(Theme.failure)
                } else {
                    Text("Paste the link a friend shared to go straight into their room.")
                }
            }
            Section {
                AsyncButton("Join This Room", action: join)
                    .disabled(text.isEmpty)
            }
        }
        .busyScope()
        .navigationTitle("Join with Link")
    }

    private func join() async {
        guard let url = URL(string: text.trimmingCharacters(in: .whitespacesAndNewlines)) else {
            problem = .malformed
            return
        }
        problem = await play.join(link: url)
    }
}
