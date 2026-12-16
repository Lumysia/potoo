import PotooAppModel
import SwiftUI
import BurrowCore

/// A moment on a page of its own: the moment, then every comment as a row, which whoever may
/// delete it can swipe away. The feed keeps a moment's latest comments inside its card, where a
/// row to swipe would have nothing to slide over.
struct MomentPage: View {
    let id: Moment.ID
    let model: MomentsModel
    @State private var composing: MomentComposer.Mode?
    @State private var viewing: MediaViewing?
    @State private var deleting: Moment?
    @State private var deletingComment: MomentComment?
    @Environment(\.dismiss) private var dismiss

    private var moment: Moment? { model.moments.first { $0.id == id } }

    var body: some View {
        List {
            if let moment {
                MomentCard(moment: moment, model: model, compose: { composing = $0 }, view: { viewing = $0 }, delete: { deleting = $0 })
                    .listRowSeparator(.hidden, edges: .top)
                if !moment.comments.isEmpty {
                    Section("Comments") {
                        ForEach(moment.comments) { comment in
                            CommentRow(comment: comment, moment: moment, model: model, reply: { composing = .reply(moment, comment) }, delete: { deletingComment = comment }, view: { viewing = $0 })
                                .listRowSeparator(comment.id == moment.comments.last?.id ? .hidden : .automatic, edges: .bottom)
                                .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                                    if model.canDelete(comment, in: moment) {
                                        Button("Delete Comment", systemImage: "trash") { deletingComment = comment }
                                            .tint(.red)
                                    }
                                }
                                .swipeActions(edge: .leading) {
                                    Button("Reply", systemImage: "arrowshape.turn.up.left") { composing = .reply(moment, comment) }
                                        .tint(.accentColor)
                                }
                        }
                    }
                }
            }
        }
        .listStyle(.plain)
        .navigationTitle("Moment")
        .toolbarTitleDisplayMode(.inline)
        .toolbar {
            if let moment {
                ToolbarItem {
                    Button("Comment", systemImage: "bubble.right") { composing = .comment(moment) }
                }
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
