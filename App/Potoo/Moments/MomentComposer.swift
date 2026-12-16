import PhotosUI
import PotooAppModel
import SwiftUI
import BurrowCore

struct MomentComposer: View {
    enum Mode: Identifiable {
        case post
        case comment(Moment)
        case reply(Moment, MomentComment)

        var id: String {
            switch self {
            case .post: "post"
            case .comment(let moment): "comment-\(moment.id)"
            case .reply(_, let comment): "reply-\(comment.id)"
            }
        }
    }

    let model: MomentsModel
    let mode: Mode
    var attaching: [URL] = []
    @Environment(\.dismiss) private var dismiss
    @Environment(PlayersModel.self) private var players
    @State private var text = ""
    @State private var picker: MediaPicker
    @State private var isConfirmingDiscard = false
    @FocusState private var isFocused: Bool

    init(model: MomentsModel, mode: Mode, attaching: [URL] = []) {
        self.model = model
        self.mode = mode
        self.attaching = attaching
        if case .post = mode {
            _picker = State(initialValue: MediaPicker(limit: MediaLimits.momentItems))
        } else {
            _picker = State(initialValue: MediaPicker(limit: MediaLimits.commentItems))
        }
    }

    private var hasContent: Bool { !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !picker.selection.isEmpty }

    var body: some View {
        NavigationStack {
            SettingsForm {
                if let context {
                    Section { context }
                }
                Section {
                    TextField(prompt, text: $text, axis: .vertical)
                        .lineLimit(4...12)
                        .focused($isFocused)
                } footer: {
                    footer
                }
                Section {
                    MediaSection(picker: picker)
                }
            }
            .navigationTitle(title)
            .failureAlert(model.failure) { model.failure = nil }
            .toolbarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { hasContent ? (isConfirmingDiscard = true) : close() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    AsyncButton(sendTitle) { if await send() { dismiss() } }
                        .disabled(!model.canSend(text: text, media: picker.selection) || picker.isImporting)
                }
            }
            .confirmationDialog("Discard what you wrote?", isPresented: $isConfirmingDiscard, titleVisibility: .visible) {
                Button("Discard", role: .destructive) { close() }
            }
            .interactiveDismissDisabled(hasContent)
            .busyScope()
        }
        .defaultFocus($isFocused, true)
        .task { isFocused = true }
        .task { await picker.attach(attaching) }
    }

    private func close() {
        picker.discard()
        dismiss()
    }

    private func send() async -> Bool {
        switch mode {
        case .post: await model.post(text, media: picker.selection)
        case .comment(let moment): await model.comment(text, media: picker.selection, on: moment)
        case .reply(let moment, let comment): await model.comment(text, media: picker.selection, on: moment, replyingTo: comment)
        }
    }

    private var title: LocalizedStringKey {
        switch mode {
        case .post: "New Moment"
        case .comment: "Comment"
        case .reply: "Reply"
        }
    }

    private var sendTitle: LocalizedStringKey {
        if case .post = mode { "Post" } else { "Send" }
    }

    private var prompt: LocalizedStringKey {
        switch mode {
        case .post: "What’s Happening?"
        case .comment: "Add a Comment"
        case .reply: "Add a Reply"
        }
    }

    @ViewBuilder private var footer: some View {
        if case .post = mode {
            Text("Your friends see this, with its likes and comments, for 30 days.")
        } else {
            Text("Everyone who can see this moment sees your comment, including people who aren’t your friends.")
        }
    }

    private var context: ComposerContext? {
        let ownName = players.active?.name
        switch mode {
        case .post:
            return nil
        case .comment(let moment):
            return ComposerContext(person: moment.author, model: model, line: "Comment on \(model.displayName(of: moment.author, ownName: ownName))’s moment", excerpt: moment.text, count: moment.attachments.count)
        case .reply(let moment, let comment):
            return ComposerContext(person: comment.author, model: model, line: "Reply to \(model.displayName(of: comment.author, ownName: ownName)) on \(model.displayName(of: moment.author, ownName: ownName))’s moment", excerpt: comment.text, count: comment.attachments.count)
        }
    }
}

private struct ComposerContext: View {
    let person: BurrowCore.PersonID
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
                    .foregroundStyle(.orange)
            }
        }
    }
}
