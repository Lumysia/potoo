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
    @State private var isShowingReaders = false
    @Environment(\.report) private var report
    @Environment(PlayersModel.self) private var players
    @Environment(\.verticalSizeClass) private var height
    @Environment(\.dynamicTypeSize) private var typeSize

    private var ownName: String? { players.active?.name }
    private var game: MomentGame? { model.game(of: moment) }
    private var isTextOnly: Bool { game == nil && moment.attachments.isEmpty }
    private var isBeside: Bool { height == .compact && !isTextOnly && !typeSize.isAccessibilitySize }
    private var textInset: CGFloat { isBeside ? 0 : 16 }

    var body: some View {
        Group {
            if isBeside {
                HStack(alignment: .top, spacing: 16) {
                    hero
                        .frame(maxWidth: .infinity)
                    VStack(alignment: .leading, spacing: 0) {
                        header
                        details
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding([.horizontal, .top], ActivityStyle.mediaInset)
            } else {
                stacked
            }
        }
        .padding(.bottom, 16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contextMenu { momentActions }
        .commentDeletion($deletingComment, in: moment, by: model)
        .presentsSheet(isPresented: $isShowingReaders) {
            PostReadersView(moment: moment, model: model)
        }
    }

    private var stacked: some View {
        VStack(alignment: .leading, spacing: 0) {
            if isTextOnly {
                header
                    .padding([.horizontal, .top], 16)
            } else {
                hero
                    .padding(.horizontal, ActivityStyle.mediaInset)
                    .padding(.top, ActivityStyle.mediaInset)
                if let game, !model.players(of: game, postedBy: moment.author).isEmpty {
                    headline
                        .font(.subheadline)
                        .padding(.horizontal, 16)
                        .padding(.top, 10)
                }
            }
            details
        }
    }

    @ViewBuilder private var details: some View {
        if !moment.text.isEmpty {
            Text(moment.text)
                .font(isTextOnly ? .title3.weight(.medium) : .body)
                .padding(.horizontal, textInset)
                .padding(.top, isTextOnly ? 10 : 12)
                #if os(macOS)
                .textSelection(.enabled)
                #endif
        }
        actions
            .padding(.horizontal, textInset)
            .padding(.top, 10)
        summary
        if let open, !moment.comments.isEmpty {
            comments(open: open)
                .padding(.horizontal, textInset)
                .padding(.top, 10)
        }
    }

    @ViewBuilder private var hero: some View {
        VStack(spacing: 8) {
            if let game {
                GameHero(game: game, author: moment.author, model: model)
                    .overlay(alignment: .top) {
                        if !isBeside { heroBar }
                    }
            }
            if !moment.attachments.isEmpty {
                MediaGrid(attachments: moment.attachments, store: model.media, fillsColumn: true, showsWhole: open == nil, open: showMedia)
                    .clipShape(.rect(cornerRadius: ActivityStyle.mediaRadius, style: .continuous))
                    .controllerFocus(shape: .rounded(ActivityStyle.mediaRadius)) { showMedia(0) }
                    .overlay(alignment: .top) {
                        if game == nil, !isBeside { heroBar }
                    }
            }
        }
    }

    private func showMedia(_ index: Int) {
        if let open { open() } else { view(MediaViewing(attachments: moment.attachments, index: index)) }
    }

    private var heroBar: some View {
        HStack(alignment: .top) {
            HStack(spacing: 8) {
                MomentAvatar(person: moment.author, model: model, size: 28)
                VStack(alignment: .leading, spacing: 0) {
                    Text(model.displayName(of: moment.author, ownName: ownName))
                        .font(.subheadline.weight(.semibold))
                    when
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .lineLimit(1)
            }
            .padding(.leading, 4)
            .padding(.trailing, 14)
            .padding(.vertical, 4)
            .glassEffect(.regular, in: .capsule)
            Spacer(minLength: 8)
            Menu {
                momentActions
            } label: {
                Label("More", systemImage: "ellipsis")
            }
            .glassCircle(side: 36)
            .controllerOpens(menu, shape: .circle)
        }
        .padding(10)
    }

    private var when: some View {
        HStack(spacing: 4) {
            Text(moment.postedAt, format: .relative(presentation: .named, unitsStyle: .abbreviated))
            if let share = model.share(of: moment) {
                Text("·")
                if model.isMine(moment.author) {
                    Button { isShowingReaders = true } label: {
                        ShareLabel(share: share)
                            .contentShape(Rectangle().inset(by: -8))
                    }
                    .buttonStyle(.plain)
                    .controllerFocus(shape: .capsule, action: { isShowingReaders = true })
                    .accessibilityHint(Text("Shows who can see this"))
                } else {
                    ShareLabel(share: share)
                }
            }
        }
    }

    private var menu: ChoiceList {
        Self.actions(for: moment, model: model, report: report, compose: compose, delete: delete)
    }

    @ViewBuilder private var momentActions: some View {
        let choices = menu.choices
        ForEach(choices.filter { !$0.isDestructive }) { ChoiceButton(choice: $0) }
        if !moment.text.isEmpty {
            ShareLink(item: moment.text)
        }
        ForEach(choices.filter(\.isDestructive)) { ChoiceButton(choice: $0) }
    }

    static func actions(for moment: Moment, model: MomentsModel, report: ReportAction?, compose: @escaping (MomentComposer.Mode) -> Void, delete: @escaping (Moment) -> Void) -> ChoiceList {
        var choices = [Choice(id: "comment", title: Text("Comment"), systemImage: "bubble.right") { compose(.comment(moment)) }]
        if !moment.text.isEmpty {
            choices.append(Choice(id: "copy", title: Text("Copy"), systemImage: "doc.on.doc") { Pasteboard.copy(moment.text, sensitive: false) })
        }
        if model.isMine(moment.author) {
            choices.append(Choice(id: "delete", title: Text("Delete Post"), systemImage: "trash", role: .destructive) { delete(moment) })
        } else if let report {
            choices.append(.report(ReportedItem(moment, name: model.name(of: moment.author).text), with: report))
        }
        return ChoiceList(id: "post-\(moment.id)", title: moment.text.isEmpty ? Text("Post") : Text(verbatim: moment.text), choices: choices)
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 10) {
            MomentAvatar(person: moment.author, model: model)
            VStack(alignment: .leading, spacing: 2) {
                headline
                    .font(.subheadline)
                when
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Menu {
                momentActions
            } label: {
                Label("More", systemImage: "ellipsis")
                    .labelStyle(.iconOnly)
                    .font(.body.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 44, height: 44)
                    .contentShape(.rect)
            }
            .bareMenu()
            .fixedSize()
            .controllerOpens(menu, shape: .circle)
            .padding([.top, .trailing], -8)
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
        if !moment.likes.isEmpty {
            HStack(spacing: 6) {
                Image(systemName: "heart.fill")
                    .foregroundStyle(Theme.like)
                likersText
                    .lineLimit(1)
            }
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .padding(.horizontal, textInset)
            .padding(.top, 8)
        }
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
        return HStack(spacing: 20) {
            Button(action: like) {
                HStack(spacing: 6) {
                    PostActionIcon(systemName: liked ? "heart.fill" : "heart")
                        .foregroundStyle(liked ? Theme.like : .primary)
                        .symbolEffect(.bounce, value: liked)
                        .contentTransition(.symbolEffect(.replace))
                    count(moment.likes.count)
                }
                .foregroundStyle(liked ? Theme.like : .secondary)
            }
            .sensoryFeedback(.impact(weight: .light), trigger: liked)
            .accessibilityLabel(liked ? Text("Unlike") : Text("Like"))
            .accessibilityValue(Text(moment.likes.count, format: .number))
            .controllerFocus(shape: .capsule, action: like)
            Button {
                compose(.comment(moment))
            } label: {
                HStack(spacing: 6) {
                    PostActionIcon(systemName: "bubble.right")
                        .foregroundStyle(.primary)
                    count(moment.comments.count)
                }
                .foregroundStyle(.secondary)
            }
            .accessibilityLabel(Text("Comment"))
            .accessibilityValue(Text(moment.comments.count, format: .number))
            .controllerFocus(shape: .capsule) { compose(.comment(moment)) }
            Spacer(minLength: 0)
            if !moment.text.isEmpty {
                ShareLink(item: moment.text) {
                    PostActionIcon(systemName: "square.and.arrow.up")
                }
                .foregroundStyle(.primary)
                .accessibilityLabel(Text("Share"))
            }
        }
        .font(.body.weight(.medium))
        .buttonStyle(.plain)
        .frame(minHeight: 32)
    }

    @ViewBuilder private func count(_ value: Int) -> some View {
        if value > 0 {
            Text(value, format: .number)
        }
    }

    private func like() {
        Task { await model.toggleLike(moment) }
    }

    private func comments(open: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            if model.hiddenCommentCount(of: moment) > 0 {
                Button("View all \(moment.comments.count) comments", action: open)
                    .buttonStyle(.plain)
                    .controllerFocus(action: open)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            ForEach(model.previewComments(of: moment)) { comment in
                CommentLine(comment: comment, moment: moment, model: model, reply: { compose(.reply(moment, comment)) }, delete: { deletingComment = comment })
            }
        }
    }
}

extension View {
    func momentDeletion(_ moment: Binding<Moment?>, by model: MomentsModel) -> some View {
        question(moment) { moment in
            ChoiceList(id: "delete-\(moment.id)", title: Text("Delete this post?"), message: Text("It disappears for your friends too."), choices: [
                Choice(id: "delete", title: Text("Delete Post"), role: .destructive) { Task { await model.delete(moment) } },
            ], startsOnCancel: true)
        }
    }

    func commentDeletion(_ comment: Binding<MomentComment?>, in moment: Moment?, by model: MomentsModel) -> some View {
        question(comment) { comment in
            ChoiceList(id: "delete-\(comment.id)", title: Text("Delete this comment?"), choices: [
                Choice(id: "delete", title: Text("Delete Comment"), role: .destructive) {
                    guard let moment else { return }
                    Task { await model.delete(comment, in: moment) }
                },
            ], startsOnCancel: true)
        }
    }
}

private extension MomentsModel {
    func actions(for comment: MomentComment, in moment: Moment, report: ReportAction?, reply: @escaping () -> Void, delete: @escaping () -> Void) -> ChoiceList {
        var choices = [Choice(id: "reply", title: Text("Reply"), systemImage: "arrowshape.turn.up.left", perform: reply)]
        if !comment.text.isEmpty {
            choices.append(Choice(id: "copy", title: Text("Copy"), systemImage: "doc.on.doc") { Pasteboard.copy(comment.text, sensitive: false) })
        }
        if let report, !isMine(comment.author) {
            choices.append(.report(ReportedItem(comment, name: name(of: comment.author).text), with: report))
        }
        if canDelete(comment, in: moment) {
            choices.append(Choice(id: "delete", title: Text("Delete Comment"), systemImage: "trash", role: .destructive, perform: delete))
        }
        return ChoiceList(id: "comment-\(comment.id)", title: comment.text.isEmpty ? Text("Comment") : Text(verbatim: comment.text), choices: choices)
    }
}

private struct PostActionIcon: View {
    let systemName: String
    @ScaledMetric(relativeTo: .body) private var side: CGFloat = 20

    var body: some View {
        Image(systemName: systemName)
            .resizable()
            .scaledToFit()
            .frame(width: side, height: side)
            .contentShape(Rectangle().inset(by: -8))
    }
}

private struct ShareLabel: View {
    let share: MomentShare

    var body: some View {
        Group {
            switch share {
            case .allFriends:
                Label("Friends", systemImage: "person.2.fill")
            case .friendsExcept(let count):
                Label("Friends except \(count)", systemImage: "person.2.fill")
            case .friends(let count):
                Label("\(count) friends", systemImage: "person.2.fill")
            case .group(let name):
                Label(name, systemImage: "person.3.fill")
            }
        }
        .labelStyle(.titleAndIcon)
        .labelIconToTitleSpacing(3)
    }
}

private struct CommentLine: View {
    let comment: MomentComment
    let moment: Moment
    let model: MomentsModel
    let reply: () -> Void
    let delete: () -> Void
    @Environment(\.report) private var report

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
        }
        .buttonStyle(.wholeArea)
        .accessibilityHint(Text("Replies to this comment"))
        .controllerFocus(action: reply)
        .contextChoices(model.actions(for: comment, in: moment, report: report, reply: reply, delete: delete))
    }
}

struct CommentRow: View {
    let comment: MomentComment
    let moment: Moment
    let model: MomentsModel
    let reply: () -> Void
    let delete: () -> Void
    let view: (MediaViewing) -> Void
    @Environment(\.report) private var report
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
                }
                .buttonStyle(.wholeArea)
                .accessibilityHint(Text("Replies to this comment"))
                .controllerFocus(action: reply)
                .contextChoices(model.actions(for: comment, in: moment, report: report, reply: reply, delete: delete))
                if !comment.attachments.isEmpty {
                    MediaGrid(attachments: comment.attachments, store: model.media, compact: true) { view(MediaViewing(attachments: comment.attachments, index: $0)) }
                }
            }
        }
    }
}

extension View {
    func opensPost(_ open: @escaping () -> Void) -> some View {
        Button(action: open) { self }
            .buttonStyle(.wholeArea)
            .accessibilityElement(children: .contain)
            .accessibilityAction(named: Text("Show Comments"), open)
    }
}
