import PotooAppModel
import SwiftUI
import BurrowCore

struct ActivitySection: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        NavigationStack {
            Group {
                if let burrow = app.identity.burrow {
                    ActivityFeed(model: app.moments(on: burrow), activity: app.friendsActivity(on: burrow))
                } else {
                    ContentUnavailableView {
                        Label("No Activity Yet", systemImage: "text.bubble")
                    } description: {
                        Text("Activity needs an online identity.")
                    } actions: {
                        Button("Set Up Online Identity", action: setUp)
                            .buttonStyle(.borderedProminent)
                            .controllerFocus(isDefault: true, shape: .capsule, action: setUp)
                    }
                    .navigationTitle("Activity")
                    .meButton()
                    .controllerFocusGroup()
                }
            }
        }
    }

    private func setUp() {
        app.identity.begin(resuming: .section(.activity))
    }
}

private struct ActivityFeed: View {
    @State private var model: MomentsModel
    @State private var activity: FriendsActivity
    @State private var width: CGFloat = 0
    @State private var isShowingPlayingNow = false
    @State private var composing: MomentComposer.Mode?
    @State private var viewing: MediaViewing?
    @State private var deleting: Moment?
    @State private var opened: Moment.ID?
    @State private var focus: FeedItem?
    @State private var roomGames: [Game] = []
    @Environment(\.showChoices) private var showChoices
    @Environment(AppModel.self) private var app
    @Environment(\.sheetOrigins) private var origins

    init(model: MomentsModel, activity: FriendsActivity) {
        _model = State(initialValue: model)
        _activity = State(initialValue: activity)
    }

    private var hasSidebar: Bool { width >= ActivityStyle.sidebarFrom }

    private var feed: MomentFeed { model.burrow.moments.feed }
    private var isSearching: Bool { !model.searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        let shown = model.shown
        return ScrollViewReader { reader in
            HStack(alignment: .top, spacing: 0) {
                Form {
                    if !hasSidebar, showsPlayingNow {
                        Section {
                            PlayingNowStrip(activity: activity, model: model, roomGames: roomGames) { isShowingPlayingNow = true }
                                .inputFocus(focus == .playingNow, .lift)
                                .id(FeedItem.playingNow)
                                .listRowBackground(Color.clear)
                                .listRowInsets(EdgeInsets())
                        }
                    }
                    posts(shown)
                }
                .formStyle(.grouped)
                .contentMargins(.horizontal, feedMargin, for: .scrollContent)
                if hasSidebar {
                    Form {
                        ActivitySidebar(activity: activity, model: model)
                    }
                    .formStyle(.grouped)
                    .inputFocus(focus == .playingNow, .lift)
                    .id(FeedItem.playingNow)
                    .frame(width: ActivityStyle.sidebarWidth)
                }
            }
            .inputCommands(handle)
            .onChange(of: focus) { _, focus in
                if let focus { withAnimation { reader.scrollTo(focus, anchor: .center) } }
            }
        }
        .onGeometryChange(for: CGFloat.self, of: \.size.width) { width = $0 }
        .task { await activity.follow() }
        .findsGamesToPlayTogether($roomGames)
        #if os(iOS)
        .toolbar(opened == nil && !isShowingPlayingNow ? .visible : .hidden, for: .tabBar)
        #endif
        .overlay {
            if !feed.hasOlder, shown.isEmpty, isSearching {
                ContentUnavailableView.search(text: model.searchText)
            }
        }
        .navigationTitle("Activity")
        .sectionSearch(text: $model.searchText)
        .toolbarWithMeButton {
            ToolbarItem {
                Button(action: compose) {
                    Label("New Post", systemImage: BarItem.newPost.symbol)
                }
                .controllerFocus(isInBar: true, shape: .circle, action: compose)
                .neutralTint()
            }
            .sheetOrigin(.newMoment, in: origins)
        }
        .controllerBar()
        .presentsSheet(item: $composing) { mode in
            MomentComposer(model: model, mode: mode)
                .sheetSize()
        }
        .mediaViewer(item: $viewing, store: model.media)
        .momentDeletion($deleting, by: model)
        .navigationDestination(item: $opened) { MomentPage(id: $0, model: model).controllerBack() }
        .navigationDestination(isPresented: $isShowingPlayingNow) { PlayingNowPage(activity: activity, model: model).controllerBack() }
        .failureAlert(model.failure, covered: composing != nil || opened != nil || app.presented != nil) { model.failure = nil }
    }

    private func compose() {
        app.open(.newMoment)
    }

    private var feedMargin: CGFloat {
        let room = hasSidebar ? width - ActivityStyle.sidebarWidth : width
        return max(0, (room - ActivityStyle.feedWidth) / 2)
    }

    @ViewBuilder
    private func posts(_ shown: [Moment]) -> some View {
        if !isSearching {
            row(.composer) {
                ComposerCard(model: model, roomGames: roomGames) { composing = .post($0) }
            }
            if !feed.hasOlder, shown.isEmpty {
                Section {
                    Text("What you and your friends post appears here.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: .infinity)
                        .listRowBackground(Color.clear)
                }
            }
        }
        ForEach(shown) { moment in
            row(opening: moment.id) {
                PostCard(moment: moment, model: model, open: { opened = moment.id }, compose: { composing = $0 }, view: { viewing = $0 }, delete: { deleting = $0 })
            }
        }
        if feed.hasOlder {
            Section {
                Group {
                    if model.loadingFailed {
                        AsyncButton("Try Again") { await model.loadOlder() }
                            .inputFocus(focus == .retry, .ring(.capsule))
                            .id(FeedItem.retry)
                    } else {
                        ProgressView()
                            .task(id: model.page) { await model.loadOlder() }
                    }
                }
                .frame(maxWidth: .infinity)
                .listRowBackground(Color.clear)
            }
        }
    }

    private var showsPlayingNow: Bool {
        if hasSidebar { return !activity.playingNow.isEmpty || !activity.playedThisWeek().isEmpty }
        return !isSearching && (!activity.playingNow.isEmpty || app.play.now != nil)
    }

    private var items: [FeedItem] {
        (showsPlayingNow ? [.playingNow] : [])
            + (isSearching ? [] : [.composer])
            + model.shown.map { .post($0.id) }
            + (feed.hasOlder && model.loadingFailed ? [.retry] : [])
    }

    private func handle(_ command: InputCommand) -> Bool {
        switch command {
        case .move(let direction):
            guard direction == .up || direction == .down else { return false }
            let moved = GridSelection.moved(from: focus, direction, columns: 1, sections: [items])
            guard moved != focus else { return false }
            focus = moved
            return true
        case .activate:
            switch focus {
            case .playingNow: isShowingPlayingNow = true
            case .composer: composing = .post(.text)
            case .post(let id): opened = id
            case .retry: Task { await model.loadOlder() }
            case nil: return false
            }
            return true
        case .menu:
            switch focus {
            case .composer:
                showChoices(ComposerCard.choices(roomGames: roomGames, app: app, compose: { composing = .post($0) }, showChoices: showChoices))
            case .post(let id):
                guard let moment = model.shown.first(where: { $0.id == id }) else { return false }
                showChoices(PostCard.actions(for: moment, model: model, compose: { composing = $0 }, delete: { deleting = $0 }))
            default:
                return false
            }
            return true
        default:
            return false
        }
    }

    private func row(_ item: FeedItem, @ViewBuilder content: () -> some View) -> some View {
        Section {
            content()
                .inputFocus(focus == item, .lift)
                .id(item)
                .listRowInsets(EdgeInsets())
        }
    }

    private func row(opening id: Moment.ID, @ViewBuilder content: () -> some View) -> some View {
        row(.post(id)) {
            Button { opened = id } label: {
                content()
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .contain)
            .accessibilityAction(named: Text("Show Comments")) { opened = id }
        }
    }
}

private enum FeedItem: Hashable {
    case playingNow
    case composer
    case post(Moment.ID)
    case retry
}

private struct ComposerCard: View {
    let model: MomentsModel
    let roomGames: [Game]
    let compose: (MomentComposer.Start) -> Void

    static func choices(roomGames: [Game], app: AppModel, compose: @escaping (MomentComposer.Start) -> Void, showChoices: @escaping (ChoiceList) -> Void) -> ChoiceList {
        ChoiceList(id: "composer", title: Text("New Post"), choices: [
            Choice(id: "photo", title: Text("Photo"), systemImage: "photo.fill") { compose(.photo) },
            Choice(id: "game", title: Text("Game"), systemImage: "gamecontroller.fill") { compose(.game) },
            Choice(id: "room", title: Text("Create Room"), systemImage: "person.2.fill") {
                showChoices(PlayTogetherGames.choices(roomGames, inviting: nil, app: app))
            },
        ])
    }

    var body: some View {
        VStack(spacing: 12) {
            Button {
                compose(.text)
            } label: {
                HStack(spacing: 10) {
                    MomentAvatar(person: model.burrow.identity.me, model: model, size: 36, opensProfile: false)
                    Text("What are you playing?")
                        .font(.body)
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            ActivityChips {
                Button { compose(.photo) } label: {
                    Label { Text("Photo") } icon: { Image(systemName: "photo.fill") }
                        .frame(maxWidth: .infinity)
                }
                Button { compose(.game) } label: {
                    Label { Text("Game") } icon: { Image(systemName: "gamecontroller.fill") }
                        .frame(maxWidth: .infinity)
                }
                HostRoomMenu(games: roomGames) {
                    Label { Text("Room") } icon: { Image(systemName: "person.2.fill") }
                        .frame(maxWidth: .infinity)
                }
            }
            .menuStyle(.button)
        }
        .padding(14)
    }
}
