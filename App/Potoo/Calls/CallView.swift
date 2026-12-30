import BurrowCore
import PotooAppModel
import PotooBurrow
import PotooInterface
import SwiftUI

struct CallView: View {
    @Bindable var calls: CallModel
    let friends: FriendsModel
    @State private var canShare = false
    @State private var canBePlayedAlong = false

    var body: some View {
        Form {
            if let call = calls.call {
                Section {
                    LabeledContent("Voice call", value: friends.burrow.conversations.list.title(of: call.scope).text)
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
                            LabeledContent(game.name, value: friends.burrow.friends.directory.name(of: game.from.person).text)
                        }
                        .disabled(game.needsDirectPath)
                    }
                    if let own = calls.sharing.own {
                        if canBePlayedAlong {
                            ForEach(own.viewers, id: \.self) { viewer in
                                Toggle("Let \(friends.burrow.friends.directory.name(of: viewer.person).text) play along", isOn: Binding(get: { own.players.contains(viewer) }, set: { plays in Task { await calls.letPlay(viewer, plays) } }))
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
        .task(id: calls.call?.scope) { canShare = await calls.canShare() }
        .task(id: calls.sharing.own?.title) { canBePlayedAlong = await calls.canBePlayedAlong() }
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
            Task { await calls.join(scope) }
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
