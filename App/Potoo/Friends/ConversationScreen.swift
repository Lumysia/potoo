import PotooAppModel
import PotooInterface
import SwiftUI
import BurrowCore

struct ConversationScreen: View {
    let friends: FriendsModel
    let scope: Scope
    @State private var view: ConversationView?
    @State private var draft = ""
    @Environment(\.scenePhase) private var scenePhase

    private var burrow: Burrow { friends.burrow }

    var body: some View {
        Group {
            if let view {
                MessagesList(view: view, me: burrow.identity.me)
                    .navigationTitle(view.title.text)
            } else {
                ProgressView()
            }
        }
        .toolbarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .bottom) {
            HStack(alignment: .bottom) {
                TextField("Message", text: $draft, axis: .vertical)
                    .lineLimit(1...5)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit(send)
                Button(action: send) {
                    Label("Send", systemImage: "arrow.up.circle.fill")
                        .labelStyle(.iconOnly)
                        .font(.title2)
                }
                .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .keyboardShortcut(.return, modifiers: .command)
            }
            .padding()
            .background(.bar)
        }
        .task { view = await burrow.conversations.open(scope) }
        .task(id: scenePhase == .active ? view?.unread.map(\.id) : nil) {
            guard scenePhase == .active, let view else { return }
            await friends.markRead(in: view)
        }
    }

    private func send() {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        draft = ""
        Task { _ = try? await burrow.conversations.send(Draft(.text(text)), to: scope) }
    }
}

private struct MessagesList: View {
    let view: ConversationView
    let me: BurrowCore.PersonID

    var body: some View {
        ScrollViewReader { proxy in
            List {
                if view.hasOlder {
                    AsyncButton("Show Earlier Messages") { try? await view.loadOlder() }
                        .frame(maxWidth: .infinity)
                }
                BackfillNote(state: view.backfill)
                ForEach(view.messages) { message in
                    MessageRow(message: message, sender: view.senderName(of: message), isMine: message.sender == me)
                        .listRowSeparator(.hidden)
                        .id(message.id)
                }
            }
            .listStyle(.plain)
            .onChange(of: view.messages.last?.id, initial: true) { _, last in
                if let last { proxy.scrollTo(last, anchor: .bottom) }
            }
        }
    }
}

private struct BackfillNote: View {
    let state: BackfillState

    var body: some View {
        switch state {
        case .complete:
            EmptyView()
        case .fetching(_, let received, let total):
            HStack {
                ProgressView()
                if let total {
                    Text("Bringing back earlier messages: \(received) of \(total)")
                } else {
                    Text("Bringing back earlier messages")
                }
            }
            .font(.footnote)
            .foregroundStyle(.secondary)
        case .waitingForSource:
            Label("Earlier messages arrive when a device that has them comes online.", systemImage: "clock")
                .font(.footnote)
                .foregroundStyle(.secondary)
        case .missing:
            Label("Some earlier messages can’t be brought back.", systemImage: "exclamationmark.circle")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }
}

private struct MessageRow: View {
    let message: Message
    let sender: PersonName
    let isMine: Bool
    @Environment(AppModel.self) private var app

    var body: some View {
        HStack {
            if isMine { Spacer(minLength: 40) }
            VStack(alignment: isMine ? .trailing : .leading, spacing: 4) {
                if !isMine, case .friend(let name) = sender {
                    Text(name).font(.caption).foregroundStyle(.secondary)
                }
                content
                if isMine, let status = message.status {
                    StatusText(status: status)
                }
            }
            if !isMine { Spacer(minLength: 40) }
        }
    }

    @ViewBuilder
    private var content: some View {
        if case .app(let payload) = message.content, payload.kind.rawValue == RoomInvite.descriptor.name,
           let invite = try? RoomInvite.decoded(from: payload.bytes, version: payload.version) {
            InviteCard(invite: invite, play: app.play)
        } else {
            Text(message.preview)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(isMine ? AnyShapeStyle(.tint) : AnyShapeStyle(.fill.secondary), in: .rect(cornerRadius: 18))
                .foregroundStyle(isMine ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
        }
    }
}

private struct StatusText: View {
    let status: MessageStatus

    var body: some View {
        Group {
            switch status {
            case .sending: Text("Sending")
            case .held: Text("Held for Delivery")
            case .delivered: Text("Delivered")
            case .read: Text("Read")
            }
        }
        .font(.caption2)
        .foregroundStyle(.secondary)
    }
}

struct InviteCard: View {
    let invite: RoomInvite
    let play: PlayModel
    @State private var problem: Reason?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(invite.pass.gameName, systemImage: "gamecontroller.fill")
                .font(.headline)
            Text("Invitation to play, until \(invite.expires, format: .dateTime.hour().minute())")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            AsyncButton("Join") { problem = await play.join(invite.pass) }
                .buttonStyle(.borderedProminent)
        }
        .padding()
        .background(.fill.tertiary, in: .rect(cornerRadius: 18))
        .failureAlert($problem)
    }
}
