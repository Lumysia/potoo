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
        _path = State(initialValue: panel.startsTogether ? [.together] : [])
    }

    var body: some View {
        NavigationStack(path: $path) {
            SettingsForm {
                Section {
                    EqualWidthStack {
                        Button {
                            path.append(.together)
                        } label: {
                        // Inside a list the icon takes the accent color and vanishes on the blue button, so it is set white here.
                            Label { Text("Play Together") } icon: { Image(systemName: "person.2.fill").foregroundStyle(.white) }
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        AsyncButton {
                            await play.playOffline()
                        } label: {
                            Label("Play Offline", systemImage: "airplane")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                    }
                    .controlSize(.large)
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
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
                }
            }
            .navigationDestination(for: PlayPanelPage.self) { page in
                switch page {
                case .together: PlayTogetherView(panel: panel, play: play)
                case .createRoom: CreateRoomView(play: play, path: $path)
                case .room(let id): RoomView(model: play.room(id), play: play)
                case .joinWithLink: JoinWithLinkView(play: play)
                case .friendRooms: FriendRoomsView(play: play)
                case .publicRooms: PublicRoomsView(play: play, path: $path)
                case .publicConsent(let purpose): PublicConsentView(play: play, purpose: purpose, path: $path)
                }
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
        .launchFeedback(play, inFront: true)
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }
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

private struct PlayTogetherView: View {
    let panel: PlayModel.Panel
    let play: PlayModel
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
                        Button("Set Up Online Identity") {
                            play.closePanel()
                            app.identity.begin(resuming: .play(panel.title))
                        }
                    }
                }
            } else {
                Section {
                    NavigationLink(value: PlayPanelPage.createRoom) {
                        Label("Create Room", systemImage: "plus.circle")
                    }
                    NavigationLink(value: PlayPanelPage.friendRooms) {
                        Label("Friends’ Rooms", systemImage: "person.2")
                    }
                    NavigationLink(value: PlayPanelPage.publicRooms) {
                        Label("Public Rooms", systemImage: "globe")
                    }
                }
                Section {
                    NavigationLink(value: PlayPanelPage.joinWithLink) {
                        Label("Join with Link", systemImage: "link")
                    }
                }
            }
        }
        .navigationTitle("Play Together")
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
                    Text(problem.message).foregroundStyle(.red)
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
