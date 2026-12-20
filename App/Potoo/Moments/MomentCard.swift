import PotooAppModel
import SwiftUI
import BurrowCore

/// A moment as the feed shows it, with its latest comments underneath and a tap opening its
/// page, and as the head of that page, where the comments follow as rows of their own.
struct MomentCard: View {
    let moment: Moment
    let model: MomentsModel
    var open: (() -> Void)?
    let compose: (MomentComposer.Mode) -> Void
    let view: (MediaViewing) -> Void
    let delete: (Moment) -> Void
    @State private var deletingComment: MomentComment?
    @Environment(PlayersModel.self) private var players

    private var ownName: String? { players.active?.name }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            MomentAvatar(person: moment.author, model: model)
            VStack(alignment: .leading, spacing: 8) {
                header
                if !moment.text.isEmpty {
                    Text(moment.text)
                        #if os(macOS)
                        .textSelection(.enabled)
                        #endif
                }
                if !moment.attachments.isEmpty {
                    MediaGrid(attachments: moment.attachments, store: model.media, fillsColumn: true, showsWhole: open == nil) { view(MediaViewing(attachments: moment.attachments, index: $0)) }
                }
                actions
                if let open { latestComments(open: open) }
            }
        }
        .padding(.vertical, 6)
        .contentShape(.rect)
        .onTapGesture { open?() }
        .accessibilityActions {
            if let open { Button("Show Comments", action: open) }
        }
        .contextMenu { momentActions }
        .commentDeletion($deletingComment, in: moment, by: model)
    }

    @ViewBuilder private var momentActions: some View {
        Button("Comment", systemImage: "bubble.right") { compose(.comment(moment)) }
        if !moment.text.isEmpty {
            Button("Copy", systemImage: "doc.on.doc") { Pasteboard.copy(moment.text, sensitive: false) }
            ShareLink(item: moment.text)
        }
        if model.isMine(moment.author) {
            Button("Delete Moment", systemImage: "trash", role: .destructive) { delete(moment) }
        }
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 1) {
                Text(model.displayName(of: moment.author, ownName: ownName))
                    .font(.headline)
                HStack(spacing: 4) {
                    RelativeTime(date: moment.postedAt)
                    if let share = model.share(of: moment) {
                        Text("·")
                        ShareLabel(share: share)
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            Spacer()
            Menu {
                momentActions
            } label: {
                Label("More", systemImage: "ellipsis")
                    .labelStyle(.iconOnly)
                    .frame(width: 44, height: 44)
                    .contentShape(.rect)
            }
            .tint(.secondary)
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .padding(.trailing, -12)
        }
    }

    private var actions: some View {
        HStack(spacing: 20) {
            Button {
                Task { await model.toggleLike(moment) }
            } label: {
                CountLabel(systemImage: model.isLiked(moment) ? "heart.fill" : "heart", count: moment.likes.count)
                    .foregroundStyle(model.isLiked(moment) ? Color.red : Color.secondary)
                    .symbolEffect(.bounce, value: model.isLiked(moment))
            }
            .sensoryFeedback(.impact(weight: .light), trigger: model.isLiked(moment))
            .accessibilityLabel(model.isLiked(moment) ? Text("Unlike") : Text("Like"))
            .accessibilityValue(Text(moment.likes.count, format: .number))
            Button {
                compose(.comment(moment))
            } label: {
                CountLabel(systemImage: "bubble.right", count: moment.comments.count)
                    .foregroundStyle(Color.secondary)
            }
            .accessibilityLabel(Text("Comment"))
            .accessibilityValue(Text(moment.comments.count, format: .number))
            Spacer()
        }
        .buttonStyle(.borderless)
        .padding(.top, 2)
    }

    @ViewBuilder
    private func latestComments(open: @escaping () -> Void) -> some View {
        if !moment.comments.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                if model.hiddenCommentCount(of: moment) > 0 {
                    Button("View all \(moment.comments.count) comments", action: open)
                        .buttonStyle(.borderless)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                ForEach(model.previewComments(of: moment)) { comment in
                    CommentRow(comment: comment, moment: moment, model: model, reply: { compose(.reply(moment, comment)) }, delete: { deletingComment = comment }, view: view)
                }
            }
            .padding(.top, 2)
        }
    }
}

extension View {
    /// Asks before deleting a moment, which leaves the friends' feeds too.
    func momentDeletion(_ moment: Binding<Moment?>, by model: MomentsModel) -> some View {
        confirmationDialog("Delete this moment?", isPresented: Binding(get: { moment.wrappedValue != nil }, set: { if !$0 { moment.wrappedValue = nil } }), titleVisibility: .visible, presenting: moment.wrappedValue) { moment in
            Button("Delete Moment", role: .destructive) { Task { await model.delete(moment) } }
        } message: { _ in
            Text("It disappears for your friends too.")
        }
    }

    /// Asks before deleting a comment on a moment.
    func commentDeletion(_ comment: Binding<MomentComment?>, in moment: Moment?, by model: MomentsModel) -> some View {
        confirmationDialog("Delete this comment?", isPresented: Binding(get: { comment.wrappedValue != nil }, set: { if !$0 { comment.wrappedValue = nil } }), titleVisibility: .visible, presenting: comment.wrappedValue) { comment in
            Button("Delete Comment", role: .destructive) {
                guard let moment else { return }
                Task { await model.delete(comment, in: moment) }
            }
        }
    }
}

private struct RelativeTime: View {
    let date: Date

    var body: some View {
        Text(date, format: .relative(presentation: .named, unitsStyle: .abbreviated))
            .font(.caption)
            .foregroundStyle(.secondary)
    }
}

private struct CountLabel: View {
    let systemImage: String
    let count: Int

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: systemImage)
                .contentTransition(.symbolEffect(.replace))
            if count > 0 {
                Text(count, format: .number)
                    .monospacedDigit()
                    .contentTransition(.numericText(value: Double(count)))
            }
        }
        .font(.subheadline)
        .contentShape(.rect)
        .animation(.snappy, value: count)
    }
}

private struct ShareLabel: View {
    let share: MomentShare

    var body: some View {
        Group {
            switch share {
            case .allFriends:
                Label("Friends", systemImage: "person.2.fill")
            case .friends(let count):
                Label("\(count) friends", systemImage: "person.2.fill")
            case .group(let name):
                Label(name, systemImage: "person.3.fill")
            }
        }
        .labelStyle(SnugLabelStyle())
    }
}

private struct SnugLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 3) {
            configuration.icon
            configuration.title
        }
    }
}

/// A comment: who wrote it, to whom when it answers someone, when, and what. A tap answers it;
/// a long press offers that with Copy and, to whoever may, Delete.
struct CommentRow: View {
    let comment: MomentComment
    let moment: Moment
    let model: MomentsModel
    let reply: () -> Void
    let delete: () -> Void
    let view: (MediaViewing) -> Void
    @Environment(PlayersModel.self) private var players

    private var ownName: String? { players.active?.name }

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            MomentAvatar(person: comment.author, model: model, size: 28)
            VStack(alignment: .leading, spacing: 4) {
                Button(action: reply) {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 4) {
                            Text(model.displayName(of: comment.author, ownName: ownName))
                                .font(.subheadline.weight(.semibold))
                            if let other = model.repliedTo(comment, in: moment) {
                                Image(systemName: "arrowshape.turn.up.left.fill")
                                    .imageScale(.small)
                                    .foregroundStyle(.secondary)
                                    .accessibilityLabel(Text("Replying to"))
                                Text(model.displayName(of: other, ownName: ownName))
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        RelativeTime(date: comment.postedAt)
                        if !comment.text.isEmpty {
                            Text(comment.text)
                                .font(.subheadline)
                                .multilineTextAlignment(.leading)
                        }
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityHint(Text("Replies to this comment"))
                .contextMenu {
                    Button("Reply", systemImage: "arrowshape.turn.up.left", action: reply)
                    if !comment.text.isEmpty {
                        Button("Copy", systemImage: "doc.on.doc") { Pasteboard.copy(comment.text, sensitive: false) }
                    }
                    if model.canDelete(comment, in: moment) {
                        Button("Delete Comment", systemImage: "trash", role: .destructive, action: delete)
                    }
                }
                if !comment.attachments.isEmpty {
                    MediaGrid(attachments: comment.attachments, store: model.media, compact: true) { view(MediaViewing(attachments: comment.attachments, index: $0)) }
                }
            }
        }
    }
}
