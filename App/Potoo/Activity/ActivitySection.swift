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
                } else if !app.identity.isSettled {
                    IdentityOpening(identity: app.identity)
                        .navigationTitle("Activity")
                        .tabRootTitle()
                        .meButton()
                        .controllerFocusGroup()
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
                    .tabRootTitle()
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

private struct NoPostsYet: View {
    let compose: () -> Void

    var body: some View {
        ContentUnavailableView {
            Label("No Activity Yet", systemImage: "text.bubble")
        } description: {
            Text("What you and your friends post appears here.")
        } actions: {
            Button("New Post", action: compose)
                .buttonStyle(.borderedProminent)
                .controllerFocus(isDefault: true, shape: .capsule, action: compose)
        }
        .controllerFocusGroup()
    }
}

private struct ActivityFeed: View {
    @State private var model: MomentsModel
    @State private var activity: FriendsActivity
    @State private var width: CGFloat = 0
    @Environment(\.verticalSizeClass) private var height
    @State private var isShowingPlayingNow = false
    @State private var composing: MomentComposer.Mode?
    @State private var viewing: MediaViewing?
    @State private var deleting: Moment?
    @State private var opened: Moment.ID?
    @State private var focus: FeedItem?
    @Environment(\.showChoices) private var showChoices
    @Environment(AppModel.self) private var app
    @Environment(\.sheetOrigins) private var origins

    init(model: MomentsModel, activity: FriendsActivity) {
        _model = State(initialValue: model)
        _activity = State(initialValue: activity)
    }

    private var hasSidebar: Bool { ActivityStyle.hasSidebar(width: width, isShort: height == .compact) }

    private var feed: MomentFeed { model.burrow.moments.feed }
    private var isSearching: Bool { !model.searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        let shown = model.shown
        return ScrollViewReader { reader in
            HStack(alignment: .top, spacing: 0) {
                List {
                    #if os(macOS)
                    if !hasSidebar, showsPlayingNow {
                        PlayingNowStrip(activity: activity, model: model) { isShowingPlayingNow = true }
                            .inputFocus(focus == .playingNow, .lift)
                            .id(FeedItem.playingNow)
                            .listRowInsets(EdgeInsets())
                            .listRowSeparator(.hidden)
                    }
                    #endif
                    posts(shown)
                }
                .listStyle(.plain)
                .readingColumn(ActivityStyle.columnWidth(isShort: height == .compact))
                .overlay {
                    if !feed.hasOlder, shown.isEmpty {
                        if isSearching {
                            ContentUnavailableView.search(text: model.searchText)
                        } else {
                            NoPostsYet(compose: compose)
                        }
                    }
                }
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
            .activityPage()
            .inputCommands(handle)
            .onChange(of: focus) { _, focus in
                if let focus { withAnimation { reader.scrollTo(focus, anchor: .center) } }
            }
        }
        .onGeometryChange(for: CGFloat.self, of: \.size.width) { width = $0 }
        .task { await activity.follow() }
        #if os(iOS)
        .toolbar(opened == nil && !isShowingPlayingNow ? .visible : .hidden, for: .tabBar)
        #endif
        .navigationTitle("Activity")
        .tabRootTitle()
        .sectionSearch(text: $model.searchText)
        .toolbarWithMeButton {
            ToolbarItem {
                Menu {
                    Button("Photo", systemImage: "photo.fill") { composing = .post(.photo) }
                    Button("Game", systemImage: "gamecontroller.fill") { composing = .post(.game) }
                    Button("Create Room", systemImage: "person.2.fill") { app.present(.playTogether(nil)) }
                } label: {
                    Label("New Post", systemImage: BarItem.newPost.symbol)
                } primaryAction: {
                    compose()
                }
                .menuIndicator(.hidden)
                .controllerFocus(isInBar: true, shape: .circle, action: compose)
                .environment(\.controllerMenu, newPostChoices)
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
        .onChange(of: app.momentToShow, initial: true) { _, moment in
            guard let moment else { return }
            opened = moment
            app.momentToShow = nil
        }
        .navigationDestination(item: $opened) { MomentPage(id: $0, model: model).coveringTabBar() }
        .navigationDestination(isPresented: $isShowingPlayingNow) { PlayingNowPage(activity: activity, model: model).coveringTabBar() }
        .failureAlert(model.failure, covered: composing != nil || opened != nil || app.presented != nil) { model.failure = nil }
    }

    private func compose() {
        app.open(.newMoment)
    }

    private var newPostChoices: ChoiceList {
        ChoiceList(id: "new-post", title: Text("New Post"), choices: [
            Choice(id: "photo", title: Text("Photo"), systemImage: "photo.fill") { composing = .post(.photo) },
            Choice(id: "game", title: Text("Game"), systemImage: "gamecontroller.fill") { composing = .post(.game) },
            Choice(id: "room", title: Text("Create Room"), systemImage: "person.2.fill") {
                app.present(.playTogether(nil))
            },
        ])
    }

    @ViewBuilder
    private func posts(_ shown: [Moment]) -> some View {
        ForEach(shown) { moment in
            row(opening: moment.id) {
                PostCard(moment: moment, model: model, open: { opened = moment.id }, compose: { composing = $0 }, view: { viewing = $0 }, delete: { deleting = $0 })
            }
            .listRowSeparator(moment.id == shown.first?.id ? .hidden : .automatic, edges: .top)
        }
        if feed.hasOlder {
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
            .listRowSeparator(.hidden)
        }
    }

    private var showsPlayingNow: Bool {
        if hasSidebar { return !activity.playingNow.isEmpty || !activity.playedThisWeek().isEmpty }
        #if os(macOS)
        return !isSearching && (!activity.playingNow.isEmpty || app.play.now != nil)
        #else
        return false
        #endif
    }

    private var items: [FeedItem] {
        (showsPlayingNow ? [.playingNow] : [])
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
            case .post(let id): opened = id
            case .retry: Task { await model.loadOlder() }
            case nil: return false
            }
            return true
        case .menu:
            switch focus {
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
        content()
            .inputFocus(focus == item, .lift)
            .id(item)
            .feedSeparators()
            .listRowInsets(EdgeInsets())
    }

    private func row(opening id: Moment.ID, @ViewBuilder content: () -> some View) -> some View {
        row(.post(id)) {
            content()
                .opensPost { opened = id }
        }
    }
}

private enum FeedItem: Hashable {
    case playingNow
    case post(Moment.ID)
    case retry
}

private extension View {
    func coveringTabBar() -> some View {
        #if os(iOS)
        carriesCall().controllerBack()
        #else
        controllerBack()
        #endif
    }
}
