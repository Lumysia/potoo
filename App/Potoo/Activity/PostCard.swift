import PotooAppModel
import PotooInterface
import SwiftUI
import BurrowCore

struct PostCard: View {
    let moment: Moment
    let model: MomentsModel
    var open: (() -> Void)?
    let compose: (MomentComposer.Mode) -> Void
    let view: (MediaViewing) -> Void
    let delete: (Moment) -> Void
    @State private var deletingComment: MomentComment?
    @ScaledMetric(relativeTo: .caption2) private var likeBadge: CGFloat = 18
    @Environment(PlayersModel.self) private var players

    private var ownName: String? { players.active?.name }
    private var game: MomentGame? { model.game(of: moment) }
    private var isTextOnly: Bool { game == nil && moment.attachments.isEmpty }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
                .padding([.horizontal, .top], 14)
            if !moment.text.isEmpty {
                Text(moment.text)
                    .font(isTextOnly ? .title3 : .body)
                    .padding(.horizontal, 14)
                    .padding(.top, isTextOnly ? 10 : 8)
                    #if os(macOS)
                    .textSelection(.enabled)
                    #endif
            }
            if let game {
                GameHero(game: game, author: moment.author, model: model)
                    .padding(.horizontal, 10)
                    .padding(.top, 12)
            }
            if !moment.attachments.isEmpty {
                MediaGrid(attachments: moment.attachments, store: model.media, fillsColumn: true, showsWhole: open == nil) { view(MediaViewing(attachments: moment.attachments, index: $0)) }
                    .clipShape(.rect(cornerRadius: ActivityStyle.mediaRadius))
                    .padding(.horizontal, 10)
                    .padding(.top, 12)
            }
            summary
            actions
                .padding(.horizontal, 10)
                .padding(.top, 10)
            if let open {
                comments(open: open)
                    .padding(.horizontal, 16)
                    .padding(.top, 12)
            }
        }
        .padding(.bottom, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contextMenu { momentActions }
        .commentDeletion($deletingComment, in: moment, by: model)
    }

    @ViewBuilder private var momentActions: some View {
        let choices = Self.choices(for: moment, model: model, compose: compose, delete: delete)
        ForEach(choices.filter { !$0.isDestructive }) { ChoiceButton(choice: $0) }
        if !moment.text.isEmpty {
            ShareLink(item: moment.text)
        }
        ForEach(choices.filter(\.isDestructive)) { ChoiceButton(choice: $0) }
    }

    /// What can be done with a post, for its context menu and a controller's menu panel; the
    /// context menu adds Share, which a panel can't offer.
    static func choices(for moment: Moment, model: MomentsModel, compose: @escaping (MomentComposer.Mode) -> Void, delete: @escaping (Moment) -> Void) -> [Choice] {
        var choices = [Choice(id: "comment", title: Text("Comment"), systemImage: "bubble.right") { compose(.comment(moment)) }]
        if !moment.text.isEmpty {
            choices.append(Choice(id: "copy", title: Text("Copy"), systemImage: "doc.on.doc") { Pasteboard.copy(moment.text, sensitive: false) })
        }
        if model.isMine(moment.author) {
            choices.append(Choice(id: "delete", title: Text("Delete Post"), systemImage: "trash", role: .destructive) { delete(moment) })
        }
        return choices
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 10) {
            MomentAvatar(person: moment.author, model: model)
            VStack(alignment: .leading, spacing: 2) {
                headline
                    .font(.subheadline)
                HStack(spacing: 4) {
                    Text(moment.postedAt, format: .relative(presentation: .named, unitsStyle: .abbreviated))
                    if let share = model.share(of: moment) {
                        Text("·")
                        ShareLabel(share: share)
                    }
                }
                .font(.footnote)
                .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Menu {
                momentActions
            } label: {
                Label("More", systemImage: "ellipsis")
                    .labelStyle(.iconOnly)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 30, height: 30)
                    .background(.fill.tertiary, in: .circle)
                    .frame(width: 44, height: 44)
                    .contentShape(.rect)
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
            .padding([.top, .trailing], -7)
        }
    }

    private var headline: Text {
        let author = Text(model.displayName(of: moment.author, ownName: ownName))
            .fontWeight(.semibold)
            .foregroundStyle(.primary)
        guard let game else { return author }
        let title = Text(game.gameName).fontWeight(.semibold).foregroundStyle(.primary)
        let others = model.players(of: game, postedBy: moment.author)
        guard !others.isEmpty else {
            return Text("\(author) played \(title)").foregroundStyle(.secondary)
        }
        let names = Text(model.names(of: others)).fontWeight(.semibold).foregroundStyle(.primary)
        return Text("\(author) played \(title) with \(names)").foregroundStyle(.secondary)
    }

    @ViewBuilder private var summary: some View {
        if !moment.likes.isEmpty || !moment.comments.isEmpty {
            HStack(spacing: 6) {
                if !moment.likes.isEmpty {
                    Image(systemName: "heart.fill")
                        .font(.system(size: likeBadge / 2, weight: .bold))
                        .foregroundStyle(Theme.onFill)
                        .frame(width: likeBadge, height: likeBadge)
                        .background(Theme.like, in: .circle)
                    likersText
                        .lineLimit(1)
                }
                Spacer(minLength: 8)
                if !moment.comments.isEmpty {
                    if let open {
                        Button(action: open) { commentCount }
                            .buttonStyle(.plain)
                    } else {
                        commentCount
                    }
                }
            }
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 16)
            .padding(.top, 11)
        }
    }

    private var commentCount: Text {
        Text("\(moment.comments.count) comments")
    }

    private var likersText: Text {
        let likers = model.likers(of: moment)
        let names = likers.named.map { model.name(of: $0).text }
        switch (names.count, likers.others) {
        case (0, let others): return Text(others, format: .number)
        case (_, 0): return Text(names.formatted(.list(type: .and)))
        case (1, let others): return Text("\(names[0]) and \(others) others")
        default: return Text("\(names[0]), \(names[1]) and \(likers.others) others")
        }
    }

    private var actions: some View {
        let liked = model.isLiked(moment)
        return HStack(spacing: 8) {
            Button {
                Task { await model.toggleLike(moment) }
            } label: {
                Label("Like", systemImage: liked ? "heart.fill" : "heart")
                    .foregroundStyle(liked ? AnyShapeStyle(Theme.like) : AnyShapeStyle(.primary))
                    .symbolEffect(.bounce, value: liked)
                    .contentTransition(.symbolEffect(.replace))
                    .frame(maxWidth: .infinity)
            }
            .sensoryFeedback(.impact(weight: .light), trigger: liked)
            .accessibilityLabel(liked ? Text("Unlike") : Text("Like"))
            .accessibilityValue(Text(moment.likes.count, format: .number))
            Button {
                compose(.comment(moment))
            } label: {
                Label("Comment", systemImage: "bubble.right")
                    .frame(maxWidth: .infinity)
            }
            .accessibilityValue(Text(moment.comments.count, format: .number))
        }
        .activityChips()
    }

    private func comments(open: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            if model.hiddenCommentCount(of: moment) > 0 {
                Button("View all \(moment.comments.count) comments", action: open)
                    .buttonStyle(.plain)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            ForEach(model.previewComments(of: moment)) { comment in
                CommentLine(comment: comment, moment: moment, model: model, reply: { compose(.reply(moment, comment)) }, delete: { deletingComment = comment })
            }
            Button {
                compose(.comment(moment))
            } label: {
                HStack(spacing: 8) {
                    MomentAvatar(person: model.burrow.identity.me, model: model, size: 24, opensProfile: false)
                    Text("Add a comment…")
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                }
                .font(.subheadline)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
        }
    }
}

extension View {
    /// Asks before a post is deleted: in the system's dialog, or in a menu panel while a
    /// controller is in use, since a controller can't answer the dialog.
    func momentDeletion(_ moment: Binding<Moment?>, by model: MomentsModel) -> some View {
        modifier(MomentDeletion(moment: moment, model: model))
    }

    func commentDeletion(_ comment: Binding<MomentComment?>, in moment: Moment?, by model: MomentsModel) -> some View {
        confirmationDialog("Delete this comment?", isPresented: Binding(get: { comment.wrappedValue != nil }, set: { if !$0 { comment.wrappedValue = nil } }), titleVisibility: .visible, presenting: comment.wrappedValue) { comment in
            Button("Delete Comment", role: .destructive) {
                guard let moment else { return }
                Task { await model.delete(comment, in: moment) }
            }
        }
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

private struct CommentLine: View {
    let comment: MomentComment
    let moment: Moment
    let model: MomentsModel
    let reply: () -> Void
    let delete: () -> Void

    var body: some View {
        Button(action: reply) {
            HStack(alignment: .top, spacing: 8) {
                MomentAvatar(person: comment.author, model: model, size: 24, opensProfile: false)
                Group {
                    if comment.text.isEmpty {
                        Text("\(Text(model.name(of: comment.author).text).fontWeight(.semibold)) \(Image(systemName: "photo"))")
                    } else {
                        Text("\(Text(model.name(of: comment.author).text).fontWeight(.semibold)) \(comment.text)")
                    }
                }
                .lineLimit(3)
                .frame(maxWidth: .infinity, alignment: .leading)
                Text(comment.postedAt, format: .relative(presentation: .named, unitsStyle: .narrow))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            .font(.subheadline)
            .multilineTextAlignment(.leading)
            .padding(.leading, comment.replyTo == nil ? 0 : 32)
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
    }
}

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
                        Text(comment.postedAt, format: .relative(presentation: .named, unitsStyle: .abbreviated))
                            .font(.caption)
                            .foregroundStyle(.secondary)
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

private struct MomentDeletion: ViewModifier {
    @Binding var moment: Moment?
    let model: MomentsModel
    @State private var presentation = QuestionPresentation<String>()

    private var question: String? {
        moment.map { "delete-\($0.id)" }
    }

    func body(content: Content) -> some View {
        let usesPanel = presentation.usesPanel(for: question)
        return content
            .confirmationDialog("Delete this post?", isPresented: Binding(get: { moment != nil && !usesPanel }, set: { if !$0 { moment = nil } }), titleVisibility: .visible, presenting: moment) { moment in
                Button("Delete Post", role: .destructive) { Task { await model.delete(moment) } }
            } message: { _ in
                Text("It disappears for your friends too.")
            }
            .choicePanel(Binding(get: {
                guard usesPanel, let shown = moment, let question else { return nil }
                return ChoiceList(id: question, title: Text("Delete this post?"), message: Text("It disappears for your friends too."), choices: [
                    Choice(id: "delete", title: Text("Delete Post"), role: .destructive) { Task { await model.delete(shown) } },
                ], startsOnCancel: true)
            }, set: { if $0 == nil { moment = nil } }))
            .asking(question, in: $presentation)
    }
}
