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
    @State private var canShare = false
    @State private var canBePlayedAlong = false

    var body: some View {
        Form {
            if let call = calls.call {
                Section {
                    LabeledContent("Voice call", value: title(of: call.place))
                    Text(call.phase == .connected ? "Connected" : "Connecting…")
                    Toggle("Microphone", isOn: Binding(get: { !call.isMuted }, set: { isOn in Task { await calls.setMuted(!isOn) } }))
                } footer: {
                    if let reason = call.mutedBecause { Text(reason.message) }
                }
                Section {
                    ForEach(calls.sharing.offered, id: \.from) { game in
                        NavigationLink {
                            SharedGameView(calls: calls, game: game)
                        } label: {
                            LabeledContent(game.name, value: name(of: game.from))
                        }
                        .disabled(game.needsDirectPath)
                    }
                    if let own = calls.sharing.own {
                        if canBePlayedAlong {
                            ForEach(own.viewers, id: \.self) { viewer in
                                Toggle("Let \(name(of: viewer)) play along", isOn: Binding(get: { own.players.contains(viewer) }, set: { plays in Task { await calls.letPlay(viewer, plays) } }))
                            }
                        }
                        AsyncButton("Stop Sharing", systemImage: "rectangle.on.rectangle.slash") { await calls.stopSharing() }
                    } else if canShare {
                        AsyncButton("Share Game", systemImage: "rectangle.on.rectangle") { await calls.share() }
                    }
                }
                Section {
                    AsyncButton("Hang Up", systemImage: "phone.down", role: .destructive) { await calls.leave() }
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle(Text("Voice call"))
        .failureAlert($calls.failure)
        .task(id: calls.call?.place) { canShare = await calls.canShare() }
        .task(id: calls.sharing.own?.title) { canBePlayedAlong = await calls.canBePlayedAlong() }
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
