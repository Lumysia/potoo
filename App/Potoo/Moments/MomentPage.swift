import PotooAppModel
import SwiftUI
import BurrowCore

/// A moment on a page of its own: the moment, then every comment as a row, which whoever may
/// delete it can swipe away, and a field at the bottom to add one. The feed keeps a moment's
/// latest comments inside its card, where a row to swipe would have nothing to slide over.
struct MomentPage: View {
    let id: Moment.ID
    let model: MomentsModel
    @State private var composing: MomentComposer.Mode?
    @State private var viewing: MediaViewing?
    @State private var deleting: Moment?
    @State private var deletingComment: MomentComment?
    @State private var answering: MomentComment?
    @Environment(\.dismiss) private var dismiss

    private var moment: Moment? { model.moments.first { $0.id == id } }

    var body: some View {
        List {
            if let moment {
                MomentCard(moment: moment, model: model, compose: { composing = $0 }, view: { viewing = $0 }, delete: { deleting = $0 })
                    .listRowSeparator(.hidden)
                if !moment.comments.isEmpty {
                    Section("Comments") {
                        ForEach(moment.comments) { comment in
                            CommentRow(comment: comment, moment: moment, model: model, reply: { answering = comment }, delete: { deletingComment = comment }, view: { viewing = $0 })
                                .listRowSeparator(comment.id == moment.comments.last?.id ? .hidden : .automatic, edges: .bottom)
                                .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                                    if model.canDelete(comment, in: moment) {
                                        Button("Delete Comment", systemImage: "trash") { deletingComment = comment }
                                            .tint(.red)
                                    }
                                }
                                .swipeActions(edge: .leading) {
                                    Button("Reply", systemImage: "arrowshape.turn.up.left") { answering = comment }
                                        .tint(.accentColor)
                                }
                        }
                    }
                }
            }
        }
        .listStyle(.plain)
        .readingColumn()
        .navigationTitle("Moment")
        .toolbarTitleDisplayMode(.inline)
        .safeAreaBar(edge: .bottom) {
            if let moment {
                CommentBar(model: model, moment: moment, answering: $answering) {
                    composing = answering.map { .reply(moment, $0) } ?? .comment(moment)
                }
                .inReadingColumn()
            }
        }
        .sheet(item: $composing) { mode in
            MomentComposer(model: model, mode: mode)
                .sheetSize()
        }
        .mediaViewer(item: $viewing, store: model.media)
        .momentDeletion($deleting, by: model)
        .commentDeletion($deletingComment, in: moment, by: model)
        .failureAlert(model.failure, covered: composing != nil) { model.failure = nil }
        .onChange(of: moment == nil) { _, isGone in
            if isGone { dismiss() }
        }
    }
}

/// The bar under a moment's page: a field for a comment and its send button, with a plus beside
/// it for a comment with photos or videos. While a comment is being answered a line above the
/// field says whose.
private struct CommentBar: View {
    let model: MomentsModel
    let moment: Moment
    @Binding var answering: MomentComment?
    let addMedia: () -> Void
    @State private var draft = ""
    @FocusState private var isFocused: Bool
    @Environment(PlayersModel.self) private var players

    private var text: String { draft.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let answering {
                HStack(spacing: 6) {
                    Text("Replying to \(model.displayName(of: answering.author, ownName: players.active?.name))")
                        .lineLimit(1)
                    Button("Cancel", systemImage: "xmark.circle.fill") { self.answering = nil }
                        .labelStyle(.iconOnly)
                        .buttonStyle(.plain)
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 54)
            }
            HStack(alignment: .bottom, spacing: 8) {
                Button("Add Photos or Videos", systemImage: "plus", action: addMedia)
                    .labelStyle(.iconOnly)
                    .buttonStyle(.glass)
                    .buttonBorderShape(.circle)
                TextField("Add a comment", text: $draft, axis: .vertical)
                    .focused($isFocused)
                    .lineLimit(1...4)
                    .textFieldStyle(.plain)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)
                    .frame(minHeight: 40)
                    .glassEffect(.regular.interactive(), in: .rect(cornerRadius: 20))
                    .onSubmit(send)
                Button("Send", systemImage: "arrow.up", action: send)
                    .labelStyle(.iconOnly)
                    .fontWeight(.bold)
                    .buttonStyle(.glassProminent)
                    .buttonBorderShape(.circle)
                    .disabled(text.isEmpty)
                    .keyboardShortcut(.return, modifiers: .command)
            }
            .controlSize(.large)
        }
        .padding(.horizontal)
        .padding(.vertical, 8)
        .onChange(of: answering) { _, comment in
            if comment != nil { isFocused = true }
        }
    }

    private func send() {
        let (sent, reply) = (text, answering)
        guard !sent.isEmpty else { return }
        draft = ""
        answering = nil
        Task {
            if !(await model.comment(sent, media: MediaSelection(limit: MediaLimits.momentItems), on: moment, replyingTo: reply)) {
                draft = sent
                answering = reply
            }
        }
    }
}
