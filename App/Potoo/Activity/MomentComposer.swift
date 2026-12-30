import BurrowCore
import PhotosUI
import PotooAppModel
import PotooInterface
import SwiftUI

struct MomentComposer: View {
    enum Start: String {
        case text, photo, game
    }

    enum Mode: Identifiable {
        case post(Start)
        case comment(Moment)
        case reply(Moment, MomentComment)

        var id: String {
            switch self {
            case .post(let start): "post-\(start.rawValue)"
            case .comment(let moment): "comment-\(moment.id)"
            case .reply(_, let comment): "reply-\(comment.id)"
            }
        }
    }

    @State private var model: MomentsModel
    let mode: Mode
    @Environment(\.dismiss) private var dismiss
    @Environment(PlayersModel.self) private var players
    @State private var text = ""
    @State private var picker: MediaPicker
    @State private var isConfirmingDiscard = false
    @State private var isPickingMedia = false
    @State private var game: MomentGame?
    @State private var recentGames: [MomentGame] = []
    @State private var audience = PostAudience.allFriends
    @FocusState private var isFocused: Bool

    init(model: MomentsModel, mode: Mode) {
        _model = State(initialValue: model)
        self.mode = mode
        if case .post = mode {
            _picker = State(initialValue: MediaPicker(limit: MediaLimits.momentItems))
        } else {
            _picker = State(initialValue: MediaPicker(limit: MediaLimits.commentItems))
        }
    }

    private var hasContent: Bool { !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !picker.selection.isEmpty || game != nil }

    private var start: Start? {
        if case .post(let start) = mode { start } else { nil }
    }

    var body: some View {
        NavigationStack {
            SettingsForm {
                if let context {
                    Section { context }
                }
                Section {
                    ProseField(title: prompt, text: $text)
                        .lineLimit(4...12)
                        .focused($isFocused)
                        .controllerField($isFocused)
                } footer: {
                    footer
                }
                if start != nil {
                    Section {
                        PostAudienceRow(audience: $audience, model: model)
                    }
                    Section {
                        GameAttachment(game: $game, games: recentGames, model: model)
                    }
                }
                Section {
                    MediaSection(picker: picker)
                }
            }
            .picksMedia(into: picker, isPresented: $isPickingMedia)
            .navigationTitle(title)
            .failureAlert(model.failure) { model.failure = nil }
            .toolbarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", action: cancel)
                        .controllerFocus(isInBar: true, action: cancel)
                }
                ToolbarItem(placement: .confirmationAction) {
                    AsyncButton(sendTitle) { if await send() { dismiss() } }
                        .defaultButton()
                        .controllerFocus(isInBar: true)
                        .disabled(!model.canSend(text: text, media: picker.selection, game: game) || !audience.hasReaders || picker.isImporting)
                }
            }
            .question(isPresented: $isConfirmingDiscard) {
                ChoiceList(id: "discard", title: Text("Discard what you wrote?"), choices: [
                    Choice(id: "discard", title: Text("Discard"), role: .destructive) { close() },
                ], startsOnCancel: true)
            }
            .interactiveDismissDisabled(hasContent)
            .busyScope()
            .controllerCommands { command in
                guard command == .back else { return false }
                cancel()
                return true
            }
        }
        .defaultFocus($isFocused, start == .text || start == nil)
        .task {
            isPickingMedia = start == .photo
            isFocused = start == .text || start == nil
            guard start != nil else { return }
            recentGames = await model.recentGames()
            if start == .game { game = game ?? recentGames.first }
        }
    }

    private func close() {
        picker.discard()
        dismiss()
    }

    private func cancel() {
        guard hasContent else { return close() }
        isConfirmingDiscard = true
    }

    private func send() async -> Bool {
        let hasMedia = !picker.selection.isEmpty
        let sent = switch mode {
        case .post: await model.post(text, media: picker.selection, game: game, to: audience)
        case .comment(let moment): await model.comment(text, media: picker.selection, on: moment)
        case .reply(let moment, let comment): await model.comment(text, media: picker.selection, on: moment, replyingTo: comment)
        }
        if sent, hasMedia { ServingWindow.open() }
        return sent
    }

    private var title: LocalizedStringKey {
        switch mode {
        case .post: "New Post"
        case .comment: "Comment"
        case .reply: "Reply"
        }
    }

    private var sendTitle: LocalizedStringKey {
        if case .post = mode { "Post" } else { "Send" }
    }

    private var prompt: LocalizedStringKey {
        switch mode {
        case .post: "What are you playing?"
        case .comment: "Add a Comment"
        case .reply: "Add a Reply"
        }
    }

    @ViewBuilder private var footer: some View {
        if case .post = mode {
            PostAudienceNote(audience: audience, model: model)
        } else {
            Text("Everyone who can see this post sees your comment, including people who aren’t your friends.")
        }
    }

    private var context: ComposerContext? {
        let ownName = players.active?.name
        switch mode {
        case .post:
            return nil
        case .comment(let moment):
            return ComposerContext(person: moment.author, model: model, line: "Comment on \(model.displayName(of: moment.author, ownName: ownName))’s post", excerpt: moment.text, count: moment.attachments.count)
        case .reply(let moment, let comment):
            return ComposerContext(person: comment.author, model: model, line: "Reply to \(model.displayName(of: comment.author, ownName: ownName)) on \(model.displayName(of: moment.author, ownName: ownName))’s post", excerpt: comment.text, count: comment.attachments.count)
        }
    }
}

private struct ComposerContext: View {
    let person: PersonID
    let model: MomentsModel
    let line: LocalizedStringKey
    let excerpt: String
    let count: Int

    var body: some View {
        HStack(spacing: 12) {
            MomentAvatar(person: person, model: model, size: 32)
            VStack(alignment: .leading, spacing: 2) {
                Text(line)
                    .font(.subheadline.weight(.semibold))
                if !excerpt.isEmpty {
                    Text(excerpt)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                } else if count > 0 {
                    Text("\(count) photos and videos")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }
}

private struct MediaSection: View {
    let picker: MediaPicker

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                MediaPickerButton(picker: picker) {
                    Label("Add Photos or Videos", systemImage: "photo.on.rectangle.angled")
                }
                Spacer()
                if picker.isImporting {
                    ProgressView().controlSize(.small)
                } else if !picker.selection.isEmpty {
                    Text("\(picker.selection.items.count) of \(picker.selection.limit)")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
            }
            if !picker.selection.isEmpty {
                PickedMediaStrip(picker: picker)
            }
            ForEach(picker.problems, id: \.self) { problem in
                Label(problem.message, systemImage: "exclamationmark.triangle")
                    .font(.footnote)
                    .foregroundStyle(Theme.warning)
            }
        }
    }
}

private struct GameAttachment: View {
    @Binding var game: MomentGame?
    let games: [MomentGame]
    let model: MomentsModel

    var body: some View {
        if let game {
            HStack(spacing: 12) {
                Image(systemName: "gamecontroller.fill")
                    .font(.title3)
                    .foregroundStyle(.secondary)
                    .frame(width: 32)
                VStack(alignment: .leading, spacing: 2) {
                    Text(game.gameName)
                        .font(.body.weight(.semibold))
                    Text(detail(of: game))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                gameMenu {
                    Text("Change")
                }
                Button("Remove Game", systemImage: "xmark.circle.fill", action: remove)
                    .labelStyle(.iconOnly)
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .controllerFocus(shape: .circle, action: remove)
            }
            .accessibilityElement(children: .contain)
        } else {
            gameMenu {
                Label("Add a Game You Played", systemImage: "gamecontroller")
            }
            .disabled(games.isEmpty)
        }
    }

    private func gameMenu(@ViewBuilder label: () -> some View) -> some View {
        Menu {
            ForEach(games, id: \.self) { candidate in
                Button {
                    game = candidate
                } label: {
                    Text(candidate.gameName)
                    Text(detail(of: candidate))
                }
            }
        } label: {
            label()
        }
        .menuIndicator(.hidden)
        .controllerOpens(ChoiceList(id: "game", title: Text("Add a Game You Played"), choices: games.enumerated().map { index, candidate in
            Choice(id: "\(index)", title: Text(candidate.gameName), isChecked: candidate == game) { game = candidate }
        }))
    }

    private func remove() {
        game = nil
    }

    private func detail(of game: MomentGame) -> String {
        let length = game.played.formatted(.units(allowed: [.hours, .minutes], width: .abbreviated))
        let ended = game.ended.formatted(.relative(presentation: .named))
        let players = model.players(of: game, postedBy: model.burrow.identity.me)
        guard !players.isEmpty else { return "\(length) · \(ended)" }
        return String(localized: "With \(model.names(of: players)) · \(length) · \(ended)")
    }
}
