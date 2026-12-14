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
    @Environment(\.horizontalSizeClass) private var sizeClass

    private var burrow: Burrow { friends.burrow }
    private var counterpart: Person? {
        if case .pair(let id) = scope { burrow.friends.directory.person(id) } else { nil }
    }

    var body: some View {
        Group {
            if let view {
                MessagesList(view: view, me: burrow.identity.me, isGroup: isGroup)
            } else {
                ProgressView()
            }
        }
        .navigationTitle(burrow.conversations.list.title(of: scope).text)
        .toolbarTitleDisplayMode(.inline)
        .toolbar { ConversationTitle(scope: scope, person: counterpart) }
        #if os(iOS)
        .toolbar(sizeClass == .compact ? .hidden : .automatic, for: .tabBar)
        #endif
        .safeAreaBar(edge: .bottom) {
            Composer(draft: $draft, send: send)
        }
        .task { view = await friends.open(scope) }
        .task(id: scenePhase == .active ? view?.unread.map(\.id) : nil) {
            guard scenePhase == .active, let view else { return }
            await friends.markRead(in: view)
        }
    }

    private var isGroup: Bool {
        if case .group = scope { true } else { false }
    }

    private func send() {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        draft = ""
        Task { _ = try? await burrow.conversations.send(Draft(.text(text)), to: scope) }
    }
}

private struct ConversationTitle: ToolbarContent {
    let scope: Scope
    let person: Person?
    @Environment(AppModel.self) private var app

    var body: some ToolbarContent {
        if let person {
            #if os(macOS)
            ToolbarItem {
                Button {
                    app.open(.friend(PotooInterface.PersonID(person.id.description)))
                } label: {
                    Label("Profile", systemImage: "person.crop.circle")
                }
            }
            #else
            ToolbarItem(placement: .principal) {
                Button {
                    app.open(.friend(PotooInterface.PersonID(person.id.description)))
                } label: {
                    VStack(spacing: 2) {
                        PersonAvatarView(person: person, size: 30)
                        Text(verbatim: person.displayName)
                            .font(.caption2)
                            .foregroundStyle(.primary)
                    }
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("\(person.displayName), Profile"))
            }
            .sharedBackgroundVisibility(.hidden)
            #endif
        }
    }
}

private struct Composer: View {
    @Binding var draft: String
    let send: () -> Void

    private var canSend: Bool { !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        GlassEffectContainer(spacing: 8) {
            HStack(alignment: .bottom, spacing: 8) {
                TextField("Message", text: $draft, axis: .vertical)
                    .lineLimit(1...5)
                    .textFieldStyle(.plain)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)
                    .glassEffect(.regular.interactive(), in: .rect(cornerRadius: 20))
                    .onSubmit(send)
                if canSend {
                    Button(action: send) {
                        Label("Send", systemImage: "arrow.up")
                            .labelStyle(.iconOnly)
                            .font(.body.weight(.semibold))
                            .frame(width: 22, height: 22)
                    }
                    .buttonStyle(.glassProminent)
                    .buttonBorderShape(.circle)
                    .keyboardShortcut(.return, modifiers: .command)
                    .transition(.scale.combined(with: .opacity))
                }
            }
            .animation(.smooth(duration: 0.2), value: canSend)
        }
        .padding(.horizontal)
        .padding(.vertical, 8)
    }
}

private struct MessagesList: View {
    let view: ConversationView
    let me: BurrowCore.PersonID
    let isGroup: Bool

    var body: some View {
        let rows = ConversationLayout.rows(for: view.messages, me: me, isGroup: isGroup)
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 0) {
                    if view.hasOlder {
                        AsyncButton("Show Earlier Messages") { try? await view.loadOlder() }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 8)
                    }
                    BackfillNote(state: view.backfill)
                    ForEach(rows) { row in
                        switch row {
                        case .timestamp(let date):
                            TimestampHeading(date: date)
                        case .bubble(let bubble):
                            MessageRow(bubble: bubble, view: view)
                                .padding(.top, bubble.startsRun ? 8 : 2)
                        }
                    }
                }
                .padding(.horizontal)
            }
            .defaultScrollAnchor(.bottom)
            .scrollDismissesKeyboard(.interactively)
            .onChange(of: rows.last?.id) { _, last in
                if let last { withAnimation { proxy.scrollTo(last, anchor: .bottom) } }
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
