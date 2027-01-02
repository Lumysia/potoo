import PotooAppModel
import PotooInterface
import SwiftUI

struct PlayPanelView: View {
    let panel: PlayModel.Panel
    let play: PlayModel
    @State private var path: [PlayPanelPage]
    @State private var detent: PresentationDetent

    init(panel: PlayModel.Panel, play: PlayModel) {
        self.panel = panel
        self.play = play
        let opening: [PlayPanelPage] = switch panel.opening {
        case .choices: []
        case .together: [.together]
        case .room(let room): [.room(room)]
        }
        _path = State(initialValue: opening)
        _detent = State(initialValue: Self.detent(for: opening))
    }

    private static func detent(for path: [PlayPanelPage]) -> PresentationDetent {
        if case .room = path.last { .large } else { .medium }
    }

    private static func detents(for path: [PlayPanelPage]) -> Set<PresentationDetent> {
        detent(for: path) == .large ? [.large] : [.medium, .large]
    }

    var body: some View {
        NavigationStack(path: $path) {
            choices
                .task { await play.followPanel() }
                .navigationTitle(panel.name)
                .toolbarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { play.closePanel() }
                            .controllerFocus(isInBar: true, shape: .capsule) { play.closePanel() }
                    }
                }
                .navigationDestination(for: PlayPanelPage.self) { page in
                    destination(page)
                        .toolbarTitleDisplayMode(.inline)
                        .controllerBack()
                }
        }
        .opacity(play.launching == nil ? 1 : 0)
        .disabled(play.launching != nil)
        .accessibilityHidden(play.launching != nil)
        .overlay {
            if play.launching != nil {
                launching
            }
        }
        .controllerCommands(isEnabled: play.launching != nil) { command in
            guard command == .back else { return false }
            play.cancelLaunch()
            return true
        }
        .onChange(of: play.roomToShow) { _, room in
            guard let room else { return }
            path.show(room)
            play.roomToShow = nil
        }
        .question(Binding(get: { play.roomInTheWay }, set: { play.roomInTheWay = $0 }), style: .alert, roomInTheWay)
        .onChange(of: path) { _, path in
            if Self.detent(for: path) == .large { detent = .large }
        }
        .presentationDetents(Self.detents(for: path), selection: $detent)
        .presentationDragIndicator(.visible)
    }

    private func roomInTheWay(_ room: RoomState) -> ChoiceList {
        ChoiceList(id: "room-in-the-way-\(room.id)", title: Text("You Already Have a Room Open"), message: Text("Your room for \(room.gameName) is still open. Close it before you create another one."), choices: [
            Choice(id: "show", title: Text("Show Room")) { path.show(room.id) },
            Choice(id: "close", title: Text("Close Room"), role: .destructive) { Task { await play.closeHostedRoom(room.id) } },
        ])
    }

    private var togetherButton: some View {
        Button {
            path.append(.together)
        } label: {
            Label("Play Together", systemImage: "person.2.fill")
                .frame(maxWidth: .infinity)
        }
    }

    private var choices: some View {
        SettingsForm {
            Section {
                EqualWidthStack {
                    if panel.options.localNetwork == nil {
                        togetherButton
                            .buttonStyle(.borderedProminent)
                            .controllerFocus(isDefault: true, shape: .capsule) { path.append(.together) }
                    } else {
                        AsyncButton {
                            await play.playOnLocalNetwork()
                        } label: {
                            Label("Play", systemImage: "play.fill")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .controllerFocus(isDefault: true, shape: .capsule)
                        togetherButton
                            .secondaryButton()
                            .controllerFocus(shape: .capsule) { path.append(.together) }
                    }
                    AsyncButton {
                        await play.playOffline()
                    } label: {
                        Label("Play Offline", systemImage: "airplane")
                            .frame(maxWidth: .infinity)
                    }
                    .secondaryButton()
                    .controllerFocus(shape: .capsule)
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
    }

    @ViewBuilder
    private func destination(_ page: PlayPanelPage) -> some View {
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

    private var launching: some View {
        VStack(spacing: 16) {
            ProgressView()
            Text(play.prompts.current == nil ? "Starting the game…" : "Waiting for your answer…")
                .foregroundStyle(.secondary)
            Button("Cancel") { play.cancelLaunch() }
                .secondaryButton()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

enum PlayPanelPage: Hashable {
    case together
    case createRoom
    case room(RoomRef)
    case joinWithLink
    case friendRooms
    case publicRooms
    case publicConsent(PublicConsentView.Purpose)
}

extension [PlayPanelPage] {
    mutating func show(_ room: RoomRef) {
        removeAll { page in
            switch page {
            case .createRoom, .publicConsent, .room: true
            case .together, .joinWithLink, .friendRooms, .publicRooms: false
            }
        }
        append(.room(room))
    }
}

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
                    Text(verbatim: room.gameName)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            } icon: {
                Image(systemName: room.kind == .public ? "globe" : "door.left.hand.open")
            }
        }
        .controllerFocus { path.append(.room(room.id)) }
    }
}

private struct PlayTogetherView: View {
    let panel: PlayModel.Panel
    let play: PlayModel
    @Binding var path: [PlayPanelPage]
    @Environment(AppModel.self) private var app

    var body: some View {
        if app.identity.isSettled {
            options
        } else {
            IdentityOpening(identity: app.identity)
                .controllerFocusGroup()
                .navigationTitle("Play Together")
        }
    }

    private var options: some View {
        SettingsForm {
            if case .unavailable(let reason) = play.together {
                Section {
                    Text(reason.message)
                    if reason.code == Reason.noOnlineIdentity.code {
                        Button("Set Up Online Identity", action: setUpIdentity)
                            .controllerFocus(action: setUpIdentity)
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
        .navigationTitle("Play Together")
    }

    private func link(_ page: PlayPanelPage, @ViewBuilder label: () -> some View) -> some View {
        NavigationLink(value: page, label: label)
            .controllerFocus { path.append(page) }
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
                    .controllerField()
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
