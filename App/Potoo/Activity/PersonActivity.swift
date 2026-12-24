import BurrowCore
import PotooAppModel
import PotooInterface
import SwiftUI

struct PersonActivityLink: View {
    let person: PersonID
    let model: MomentsModel

    var body: some View {
        PageLink {
            PersonActivityPage(person: person)
        } label: {
            PersonActivityPreview(posts: model.posts(by: person), model: model)
        }
    }
}

private struct PersonActivityPreview: View {
    let posts: [Moment]
    let model: MomentsModel

    private static let thumbnails = 3

    private enum Thumbnail {
        case photo(Attachment)
        case game(TitleID)
    }

    private var thumbnails: [Thumbnail] {
        var found: [Thumbnail] = []
        for moment in posts {
            if let game = model.game(of: moment) { found.append(.game(game.title)) }
            found += moment.attachments.map(Thumbnail.photo)
            if found.count >= Self.thumbnails { break }
        }
        return Array(found.prefix(Self.thumbnails))
    }

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Activity")
                    .font(.headline)
                if let latest = posts.first {
                    Text(verbatim: summary(of: latest))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                    Text(latest.postedAt, format: .relative(presentation: .named))
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                } else {
                    Text("See posts and games")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
            HStack(spacing: 4) {
                ForEach(Array(thumbnails.enumerated()), id: \.offset) { _, thumbnail in
                    Group {
                        switch thumbnail {
                        case .photo(let attachment): MediaTile(attachment: attachment, store: model.media)
                        case .game(let title): GameBadge(title: title, size: 52)
                        }
                    }
                    .frame(width: 52, height: 52)
                    .clipShape(.rect(cornerRadius: 10, style: .continuous))
                }
            }
            .accessibilityHidden(true)
        }
        .padding(.vertical, 4)
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
        .accessibilityHint(Text("Shows all posts"))
    }

    private func summary(of moment: Moment) -> String {
        let text = moment.text.trimmingCharacters(in: .whitespacesAndNewlines)
        if !text.isEmpty { return text }
        if let game = model.game(of: moment) { return String(localized: "Activity Played \(game.gameName)") }
        return String(localized: "\(moment.attachments.count) photos")
    }
}

struct PersonActivityPage: View {
    let person: PersonID
    @Environment(AppModel.self) private var app

    var body: some View {
        if let burrow = app.identity.burrow {
            PersonActivityFeed(person: person, model: app.moments(on: burrow), activity: app.friendsActivity(on: burrow))
        }
    }
}

private struct PersonActivityFeed: View {
    let person: PersonID
    @State private var model: MomentsModel
    @State private var activity: FriendsActivity
    @State private var composing: MomentComposer.Mode?
    @State private var viewing: MediaViewing?
    @State private var deleting: Moment?
    @State private var opened: Moment.ID?
    @State private var width: CGFloat = 0
    @Environment(PlayersModel.self) private var players

    init(person: PersonID, model: MomentsModel, activity: FriendsActivity) {
        self.person = person
        _model = State(initialValue: model)
        _activity = State(initialValue: activity)
    }

    private var name: String { model.displayName(of: person, ownName: players.active?.name) }
    private var now: FriendsActivity.Now? { activity.playingNow.first { $0.person.id == person } }

    var body: some View {
        let posts = model.posts(by: person)
        let feed = model.burrow.moments.feed
        Form {
            PersonActivityHeader(person: person, name: name, now: now, model: model)
            ForEach(posts) { moment in
                Section {
                    Button { opened = moment.id } label: {
                        PostCard(moment: moment, model: model, open: { opened = moment.id }, compose: { composing = $0 }, view: { viewing = $0 }, delete: { deleting = $0 })
                    }
                    .buttonStyle(.plain)
                    .accessibilityElement(children: .contain)
                    .accessibilityAction(named: Text("Show Comments")) { opened = moment.id }
                    .listRowInsets(EdgeInsets())
                }
            }
            Section {
                Group {
                    if feed.hasOlder {
                        if model.loadingFailed {
                            AsyncButton("Try Again") { await model.loadOlder() }
                                .controllerFocus()
                        } else {
                            ProgressView()
                                .task(id: model.page) { await model.loadOlder() }
                        }
                    } else if posts.isEmpty {
                        Group {
                            if model.isMine(person) {
                                Text("What you post appears here.")
                            } else {
                                Text("\(name) hasn’t posted yet.")
                            }
                        }
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                    }
                }
                .frame(maxWidth: .infinity)
                .listRowBackground(Color.clear)
            }
        }
        .formStyle(.grouped)
        .onGeometryChange(for: CGFloat.self, of: \.size.width) { width = $0 }
        .contentMargins(.horizontal, max(0, (width - ActivityStyle.feedWidth) / 2), for: .scrollContent)
        .task { await activity.follow() }
        .navigationTitle(Text("Activity"))
        .toolbarTitleDisplayMode(.inline)
        .presentsSheet(item: $composing) { mode in
            MomentComposer(model: model, mode: mode)
                .sheetSize()
        }
        .mediaViewer(item: $viewing, store: model.media)
        .momentDeletion($deleting, by: model)
        .navigationDestination(item: $opened) { MomentPage(id: $0, model: model).controllerBack() }
        .failureAlert(model.failure, covered: composing != nil || opened != nil) { model.failure = nil }
    }
}

private struct PersonActivityHeader: View {
    let person: PersonID
    let name: String
    let now: FriendsActivity.Now?
    let model: MomentsModel
    @Environment(AppModel.self) private var app

    var body: some View {
        Section {
            VStack(spacing: 10) {
                MomentAvatar(person: person, model: model, size: 88, opensProfile: false)
                Text(verbatim: name)
                    .font(.title2.bold())
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity)
            .listRowBackground(Color.clear)
        }
        if let now {
            Section {
                HStack(spacing: 12) {
                    GameBadge(title: now.title, size: 44)
                    VStack(alignment: .leading, spacing: 2) {
                        (now.isPlaying ? Text("Playing \(now.gameName)") : Text(verbatim: now.gameName))
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(1)
                        NowStatus(now: now)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                    if now.canJoin, let room = now.room {
                        Button("Join") { app.open(.join(room.pass)) }
                            .buttonStyle(.borderedProminent)
                            .buttonBorderShape(.capsule)
                            .controllerFocus(shape: .capsule) { app.open(.join(room.pass)) }
                    }
                }
            }
        }
    }
}
