import PotooAppModel
import SwiftUI
import BurrowCore
struct MomentPage: View {
    let id: Moment.ID
    let model: MomentsModel
    @State private var composing: MomentComposer.Mode?
    @State private var viewing: MediaViewing?
    @State private var deleting: Moment?
    @State private var deletingComment: MomentComment?
    @State private var answering: MomentComment?
    @Environment(\.dismiss) private var dismiss
    @Environment(PlayersModel.self) private var players

    private var moment: Moment? { model.moments.first { $0.id == id } }

    var body: some View {
        List {
            if let moment {
                PostCard(moment: moment, model: model, compose: { composing = $0 }, view: { viewing = $0 }, delete: { deleting = $0 })
                    .listRowSeparator(.hidden)
                    .listRowInsets(EdgeInsets())
                if !moment.comments.isEmpty {
                    Section("Comments") {
                        ForEach(moment.comments) { comment in
                            CommentRow(comment: comment, moment: moment, model: model, reply: { answering = comment }, delete: { deletingComment = comment }, view: { viewing = $0 })
                                .listRowSeparator(comment.id == moment.comments.last?.id ? .hidden : .automatic, edges: .bottom)
                                .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                                    if model.canDelete(comment, in: moment) {
                                        Button("Delete Comment", systemImage: "trash") { deletingComment = comment }
                                            .tint(Theme.destructive)
                                    }
                                }
                                .swipeActions(edge: .leading) {
                                    Button("Reply", systemImage: "arrowshape.turn.up.left") { answering = comment }
                                        .tint(Theme.reply)
                                }
                        }
                    }
                }
            }
        }
        .listStyle(.plain)
        .readingColumn()
        .navigationTitle(moment.map { Text("\(model.displayName(of: $0.author, ownName: players.active?.name))’s Post") } ?? Text(verbatim: ""))
        .toolbarTitleDisplayMode(.inline)
        .safeAreaBar(edge: .bottom) {
            if let moment {
                CommentBar(model: model, moment: moment, answering: $answering) {
                    composing = answering.map { .reply(moment, $0) } ?? .comment(moment)
                }
                .inReadingColumn()
            }
        }
        .presentsSheet(item: $composing) { mode in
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
                    Button("Cancel", systemImage: "xmark.circle.fill", action: stopAnswering)
                        .labelStyle(.iconOnly)
                        .buttonStyle(.plain)
                        .controllerFocus(shape: .circle, action: stopAnswering)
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
                    .controllerFocus(shape: .circle, action: addMedia)
                TextField("Add a comment", text: $draft, axis: .vertical)
                    .focused($isFocused)
                    .lineLimit(1...4)
                    .textFieldStyle(.plain)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)
                    .frame(minHeight: 40)
                    .glassEffect(.regular.interactive(), in: .rect(cornerRadius: 20))
                    .onSubmit(send)
                    .controllerField($isFocused)
                Button("Send", systemImage: "arrow.up", action: send)
                    .labelStyle(.iconOnly)
                    .fontWeight(.bold)
                    .buttonStyle(.glassProminent)
                    .buttonBorderShape(.circle)
                    .disabled(text.isEmpty)
                    .keyboardShortcut(.return, modifiers: .command)
                    .controllerFocus(shape: .circle, action: send)
            }
            .controlSize(.large)
        }
        .padding(.horizontal)
        .padding(.vertical, 8)
        .onChange(of: answering) { _, comment in
            if comment != nil { isFocused = true }
        }
    }

    private func stopAnswering() {
        answering = nil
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
