import BurrowCore
import PotooAppModel
import PotooBurrow
import PotooInterface
import SwiftUI

struct CallView: View {
    @Bindable var calls: CallModel
    let friends: FriendsModel
    @Environment(AppModel.self) private var app
    @State private var seatNames: [PersonRef: String] = [:]

    var body: some View {
        Form {
            if let call = calls.call {
                Section {
                    LabeledContent("Voice call", value: title(of: call.place))
                    Text(call.phase == .connected ? "Connected" : "Connecting…")
                    Toggle("Microphone", isOn: Binding(get: { !call.isMuted }, set: { isOn in Task { await calls.setMuted(!isOn) } }))
                        .controllerFocus { Task { await calls.setMuted(!call.isMuted) } }
                } footer: {
                    if let reason = call.mutedBecause { Text(reason.message) }
                }
                if !calls.sharing.offered.isEmpty || calls.sharing.own != nil || calls.canShare {
                    Section {
                        ForEach(calls.sharing.offered, id: \.from) { game in
                            PageLink {
                                SharedGameView(calls: calls, game: game)
                            } label: {
                                LabeledContent(game.name, value: name(of: game.from))
                            }
                            .disabled(game.needsDirectPath)
                        }
                        if let own = calls.sharing.own {
                            if calls.canBePlayedAlong {
                                ForEach(own.viewers, id: \.self) { viewer in
                                    Toggle("Let \(name(of: viewer)) play along", isOn: Binding(get: { own.players.contains(viewer) }, set: { plays in Task { await calls.letPlay(viewer, plays) } }))
                                        .controllerFocus { Task { await calls.letPlay(viewer, !own.players.contains(viewer)) } }
                                }
                            }
                            AsyncButton("Stop Sharing", systemImage: "rectangle.on.rectangle.slash") { await calls.stopSharing() }
                                .controllerFocus()
                        } else if calls.canShare {
                            AsyncButton("Share Game", systemImage: "rectangle.on.rectangle") { await calls.share() }
                                .controllerFocus()
                        }
                    }
                }
                Section {
                    AsyncButton("Hang Up", systemImage: "phone.down", role: .destructive) { await calls.leave() }
                        .controllerFocus()
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle(Text("Voice call"))
        .failureAlert($calls.failure)
        .task(id: calls.sharing) { seatNames = await calls.seatNames() }
    }

    private func title(of place: CallPlace) -> String {
        switch place {
        case .chat(let scope): friends.burrow.conversations.list.title(of: scope).text
        case .room: String(localized: "Room")
        }
    }

    private func name(of peer: PeerDevice) -> String {
        let person = PersonRef(peer.person)
        return PersonNameText.name(of: person, fallback: seatNames[person], in: app)
    }
}

struct CallButton: View {
    let calls: CallModel
    let friends: FriendsModel
    let scope: Scope
    @State private var isShown = false

    var body: some View {
        Button("Voice call", systemImage: "phone") {
            isShown = true
            Task { await calls.join(.chat(scope)) }
        }
        .labelStyle(.iconOnly)
        .presentsSheet(isPresented: $isShown) {
            NavigationStack {
                CallView(calls: calls, friends: friends)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) { Button(role: .close) { isShown = false } }
                    }
            }
            .sheetSize()
        }
    }
}
