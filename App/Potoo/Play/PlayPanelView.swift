import PotooAppModel
import PotooInterface
import SwiftUI

struct PlayPanelView: View {
    let panel: PlayModel.Panel
    let play: PlayModel
    @State private var path: [PlayPanelPage] = []

    var body: some View {
        NavigationStack(path: $path) {
            List {
                Section {
                    EqualWidthStack {
                        Button {
                            path.append(.together)
                        } label: {
                            Label("Play Together", systemImage: "person.2.fill")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        Button {
                            Task { await play.playOffline() }
                        } label: {
                            Label("Play Offline", systemImage: "airplane")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                    }
                    .controlSize(.large)
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
                } footer: {
                    Text("Play Offline turns off the internet and local wireless for this game until you quit.")
                }
            }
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
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }
}

enum PlayPanelPage: Hashable {
    case together
    case createRoom
    case room(RoomID)
    case joinWithLink
}

private struct PlayTogetherView: View {
    let panel: PlayModel.Panel
    let play: PlayModel

    var body: some View {
        List {
            if case .unavailable(let reason) = panel.options.together {
                Section {
                    Text(reason.message)
                }
            } else {
                Section {
                    NavigationLink(value: PlayPanelPage.createRoom) {
                        Label("Create Room", systemImage: "plus.circle")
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
        Form {
            Section {
                TextField("Room Link", text: $text, prompt: Text(verbatim: "potoo://join/…"))
                    .textContentType(.URL)
                    .autocorrectionDisabled()
                    #if os(iOS)
                    .textInputAutocapitalization(.never)
                    .keyboardType(.URL)
                    #endif
                    .onSubmit(join)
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
                Button("Join This Room", action: join)
                    .disabled(text.isEmpty)
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Join with Link")
    }

    private func join() {
        guard let url = URL(string: text.trimmingCharacters(in: .whitespacesAndNewlines)) else {
            problem = .malformed
            return
        }
        Task { problem = await play.join(link: url) }
    }
}
