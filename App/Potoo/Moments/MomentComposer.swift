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
    @Environment(\.dismiss) private var dismiss
    @Environment(PlayersModel.self) private var players
    @State private var text = ""
    @State private var selection: MediaSelection
    @State private var picked: [PhotosPickerItem] = []
    @State private var isImporting = false
    @State private var problems: [MediaProblem] = []
    @State private var isConfirmingDiscard = false
    @FocusState private var isFocused: Bool

    init(model: MomentsModel, mode: Mode) {
        self.model = model
        self.mode = mode
        if case .post = mode {
            _selection = State(initialValue: MediaSelection(limit: MediaLimits.momentItems))
        } else {
            _selection = State(initialValue: MediaSelection(limit: MediaLimits.commentItems))
        }
    }

    private var hasContent: Bool { !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !selection.isEmpty }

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
                    MediaStrip(selection: $selection, picked: $picked, isImporting: isImporting, problems: problems)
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
                        .disabled(!model.canSend(text: text, media: selection) || isImporting)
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
        .onChange(of: picked) { _, items in
            guard !items.isEmpty else { return }
            Task { await importMedia(items) }
        }
    }

    private func close() {
        MediaImport.discard(selection.items)
        dismiss()
    }

    private func send() async -> Bool {
        switch mode {
        case .post: await model.post(text, media: selection)
        case .comment(let moment): await model.comment(text, media: selection, on: moment)
        case .reply(let moment, let comment): await model.comment(text, media: selection, on: moment, replyingTo: comment)
        }
    }

    private func importMedia(_ items: [PhotosPickerItem]) async {
        isImporting = true
        let drafts = await MediaImport.drafts(from: items)
        problems = selection.add(drafts)
        MediaImport.discard(drafts.filter { draft in !selection.items.contains { $0.id == draft.id } })
        picked = []
        isImporting = false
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

private struct MediaStrip: View {
    @Binding var selection: MediaSelection
    @Binding var picked: [PhotosPickerItem]
    let isImporting: Bool
    let problems: [MediaProblem]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                PhotosPicker(selection: $picked, maxSelectionCount: max(1, selection.remaining), matching: .any(of: [.images, .videos]), preferredItemEncoding: .current) {
                    Label("Add Photos or Videos", systemImage: "photo.on.rectangle.angled")
                }
                .disabled(selection.remaining == 0 || isImporting)
                Spacer()
                if isImporting {
                    ProgressView().controlSize(.small)
                } else if !selection.isEmpty {
                    Text("\(selection.items.count) of \(selection.limit)")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
            }
            if !selection.isEmpty {
                ScrollView(.horizontal) {
                    HStack(spacing: 8) {
                        ForEach(selection.items) { item in
                            Thumbnail(item: item) { selection.remove(item.id); MediaImport.discard([item]) }
                        }
                    }
                }
                .scrollIndicators(.hidden)
            }
            ForEach(problems, id: \.self) { problem in
                Label(problem.message, systemImage: "exclamationmark.triangle")
                    .font(.footnote)
                    .foregroundStyle(.orange)
            }
        }
    }
}

private struct Thumbnail: View {
    let item: MediaDraft
    let remove: () -> Void

    var body: some View {
        Color.clear
            .frame(width: 72, height: 72)
            .overlay {
                if let image = Image(previewData: item.preview) {
                    image.resizable().scaledToFill()
                } else {
                    Rectangle().fill(.fill.tertiary)
                        .overlay { Image(systemName: item.kind.symbol).foregroundStyle(.secondary) }
                }
            }
            .overlay {
                if item.kind == .video {
                    Image(systemName: "play.circle.fill")
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(.white, .black.opacity(0.5))
                }
            }
            .clipShape(.rect(cornerRadius: 8))
            .overlay(alignment: .topTrailing) {
                Button(action: remove) {
                    Label("Remove", systemImage: "xmark.circle.fill")
                        .labelStyle(.iconOnly)
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(.white, .black.opacity(0.6))
                }
                .buttonStyle(.borderless)
                .padding(3)
            }
            .accessibilityElement(children: .contain)
    }
}

private extension MediaProblem {
    var message: LocalizedStringResource {
        switch self {
        case .tooMany(let limit): "Only \(limit) can be added."
        case .tooBig(let name, let limit): "\(name) is bigger than \(limit.formatted(.byteCount(style: .file)))."
        }
    }
}
