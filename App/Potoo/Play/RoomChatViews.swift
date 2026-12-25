import PotooAppModel
import PotooInterface
import SwiftUI

struct RoomChatLines: View {
    let chat: RoomChatModel

    var body: some View {
        LazyVStack(spacing: 2) {
            Label("Room Chat", systemImage: "timer")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
                .accessibilityAddTraits(.isHeader)
            ForEach(RoomChatLayout.rows(for: chat.lines)) { row in
                RoomLineView(row: row, chat: chat)
            }
        }
        .onChange(of: chat.unread, initial: true) { _, unread in
            guard unread > 0 else { return }
            Task { await chat.markRead() }
        }
    }
}

private struct RoomLineView: View {
    let row: RoomLineRow
    let chat: RoomChatModel
    @Environment(AppModel.self) private var app

    private var line: RoomLine { row.line }
    private var side: HorizontalAlignment { line.isMine ? .trailing : .leading }
    private static let widest: CGFloat = 580

    var body: some View {
        if let said = line.said {
            saying(said)
        } else {
            note
        }
    }

    private var note: some View {
        let time = Text(line.sent, style: .time)
        let name = PersonNameText.name(of: line.author.person, fallback: line.author.name, in: app)
        return Group {
            switch (line.body, line.isMine) {
            case (.left, true): Text("You left · \(time)")
            case (.left, false): Text("\(name) left · \(time)")
            case (_, true): Text("You joined · \(time)")
            case (_, false): Text("\(name) joined · \(time)")
            }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .frame(maxWidth: .infinity)
        .padding(.vertical, 6)
    }

    private func saying(_ said: Text) -> some View {
        HStack(alignment: .bottom, spacing: 6) {
            if line.isMine {
                Spacer(minLength: 56)
            } else {
                avatar
            }
            VStack(alignment: side, spacing: 2) {
                if row.startsRun, !line.isMine {
                    Text("\(line.speaker(in: app)) · \(Text(line.sent, style: .time))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 12)
                }
                bubble(said)
                if line.isMine { status }
            }
            if !line.isMine { Spacer(minLength: 56) }
        }
        .frame(maxWidth: Self.widest, alignment: Alignment(horizontal: side, vertical: .center))
        .frame(maxWidth: .infinity, alignment: Alignment(horizontal: side, vertical: .center))
        .padding(.top, row.startsRun ? 8 : 0)
    }

    @ViewBuilder
    private var avatar: some View {
        if row.endsRun {
            PersonIconView(person: line.author.person, size: 28)
                .accessibilityHidden(true)
        } else {
            Color.clear.frame(width: 28, height: 28)
        }
    }

    private func bubble(_ said: Text) -> some View {
        said
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .padding(line.isMine ? .trailing : .leading, BubbleShape.tailWidth)
            .background(line.isMine ? AnyShapeStyle(.tint) : AnyShapeStyle(.fill.secondary), in: BubbleShape(isMine: line.isMine, hasTail: row.endsRun))
            .foregroundStyle(line.isMine ? AnyShapeStyle(Theme.onFill) : AnyShapeStyle(.primary))
            .opacity(line.delivery == .sending ? 0.6 : 1)
            .contextMenu {
                if case .text(let text) = line.body {
                    Button("Copy", systemImage: "doc.on.doc") { Pasteboard.copy(text, sensitive: false) }
                }
            }
            #if os(macOS)
            .textSelection(.enabled)
            #endif
    }

    @ViewBuilder
    private var status: some View {
        switch line.delivery {
        case .sent:
            EmptyView()
        case .sending:
            Text("Sending")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 4)
        case .failed:
            Button("Not Sent", systemImage: "exclamationmark.circle", action: sendAgain)
                .font(.caption2)
                .foregroundStyle(Theme.failure)
                .buttonStyle(.plain)
                .padding(.horizontal, 4)
                .controllerFocus(shape: .capsule, action: sendAgain)
                .accessibilityHint(Text("Try Again"))
        }
    }

    private func sendAgain() {
        Task { await chat.sendAgain(line) }
    }
}

struct RoomChatComposer: View {
    @Bindable var chat: RoomChatModel
    @FocusState private var isFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            RoomPhraseRow(chat: chat)
            ComposerBar(prompt: "Message the Room", text: $chat.draft, banner: banner, isFocused: $isFocused, canSend: chat.canSend) {
                Task { await chat.send() }
            }
        }
    }

    private var banner: ComposerBanner? {
        chat.failure.map { failure in
            ComposerBanner(title: Text(failure.message), detail: nil) { chat.failure = nil }
        }
    }
}

private struct RoomPhraseRow: View {
    let chat: RoomChatModel

    var body: some View {
        ScrollView(.horizontal) {
            GlassEffectContainer(spacing: 8) {
                HStack(spacing: 8) {
                    ForEach(RoomPhrase.allCases, id: \.self) { phrase in
                        Button { say(phrase) } label: { phrase.text }
                            .buttonStyle(.glass)
                            .controllerFocus(shape: .capsule) { say(phrase) }
                    }
                }
                .padding(.horizontal)
                .padding(.vertical, 4)
            }
        }
        .scrollIndicators(.hidden)
        .scrollClipDisabled()
    }

    private func say(_ phrase: RoomPhrase) {
        Task { await chat.send(phrase) }
    }
}
