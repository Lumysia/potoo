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
    @Environment(AppModel.self) private var app
    @Environment(\.scenePhase) private var scenePhase

    private struct Sight: Hashable {
        let moment: Moment.ID
        let isShown: Bool
    }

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
                CommentBar(model: model, moment: moment, answering: $answering)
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
        .task(id: Sight(moment: id, isShown: scenePhase == .active)) { await app.notices.keepSeen(id, isShown: scenePhase == .active) }
        .task(id: id) {
            if await !model.find(id) { dismiss() }
        }
        .onChange(of: moment?.id) { before, now in
            if before == id, now == nil { dismiss() }
        }
    }
}

private struct CommentBar: View {
    let model: MomentsModel
    let moment: Moment
    @Binding var answering: MomentComment?
    @State private var draft = ""
    @State private var picker = MediaPicker(limit: MediaLimits.commentItems)
    @State private var isPickingMedia = false
    @FocusState private var isFocused: Bool
    @Environment(PlayersModel.self) private var players

    var body: some View {
        ComposerBar(prompt: "Add a comment", text: $draft, picker: picker, banner: banner, isFocused: $isFocused, canSend: model.canSend(text: draft, media: picker.selection), submit: send) {
            Button("Add Photos or Videos", systemImage: "plus", action: pickMedia)
                .disabled(!picker.canAdd)
                .controllerFocus(shape: .circle, action: pickMedia)
                .picksMedia(into: picker, isPresented: $isPickingMedia)
        }
        .onChange(of: answering) { _, comment in
            if comment != nil { isFocused = true }
        }
    }

    private var banner: ComposerBanner? {
        answering.map { comment in
            ComposerBanner(title: Text("Replying to \(model.displayName(of: comment.author, ownName: players.active?.name))"), detail: comment.text) { answering = nil }
        }
    }

    private func pickMedia() {
        isPickingMedia = true
    }

    private func send() {
        let (text, media, reply) = (draft, picker.selection, answering)
        guard model.canSend(text: text, media: media), !picker.isImporting else { return }
        draft = ""
        answering = nil
        picker.finish()
        Task {
            if await model.comment(text, media: media, on: moment, replyingTo: reply) {
                if !media.isEmpty { ServingWindow.open() }
            } else {
                draft = [text, draft].filter { !$0.isEmpty }.joined(separator: "\n")
                if answering == nil { answering = reply }
                picker.putBack(media)
            }
        }
    }
}
