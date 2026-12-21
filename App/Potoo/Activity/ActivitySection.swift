import PotooAppModel
import SwiftUI
import BurrowCore

struct ActivitySection: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        NavigationStack {
            Group {
                if let burrow = app.identity.burrow {
                    ActivityFeed(model: app.moments(on: burrow))
                } else {
                    ContentUnavailableView {
                        Label("No Activity Yet", systemImage: "text.bubble")
                    } description: {
                        Text("Activity needs an online identity.")
                    } actions: {
                        Button("Set Up Online Identity") { app.identity.begin(resuming: .section(.activity)) }
                            .buttonStyle(.borderedProminent)
                    }
                    .navigationTitle("Activity")
                    .meButton()
                }
            }
        }
    }
}

private struct ActivityFeed: View {
    @State private var model: MomentsModel
    @State private var composing: MomentComposer.Mode?
    @State private var viewing: MediaViewing?
    @State private var deleting: Moment?
    @State private var opened: Moment.ID?
    @Environment(AppModel.self) private var app
    @Environment(\.sheetOrigins) private var origins

    init(model: MomentsModel) {
        _model = State(initialValue: model)
    }

    private var feed: MomentFeed { model.burrow.moments.feed }
    private var isSearching: Bool { !model.searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        @Bindable var app = app
        let shown = model.shown
        return ScrollView {
            LazyVStack(spacing: 0) {
                if !isSearching {
                    row {
                        ComposerCard(model: model) { composing = .post($0) }
                    }
                    if !feed.hasOlder, shown.isEmpty {
                        Text("What you and your friends post appears here.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .padding(32)
                    }
                }
                ForEach(shown) { moment in
                    row(opening: moment.id) {
                        PostCard(moment: moment, model: model, open: { opened = moment.id }, compose: { composing = $0 }, view: { viewing = $0 }, delete: { deleting = $0 })
                    }
                }
                if feed.hasOlder {
                    Group {
                        if model.loadingFailed {
                            AsyncButton("Try Again") { await model.loadOlder() }
                        } else {
                            ProgressView()
                                .task(id: model.page) { await model.loadOlder() }
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .padding()
                }
            }
            .padding(.vertical, ActivityStyle.gap / 2)
        }
        .background(ActivityStyle.page)
        #if os(iOS)
        .toolbar(opened == nil ? .visible : .hidden, for: .tabBar)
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
                Button {
                    app.isComposingMoment = true
                } label: {
                    Label("New Post", systemImage: "square.and.pencil")
                }
            }
            .sheetOrigin(.newMoment, in: origins)
        }
        .sheet(isPresented: $app.isComposingMoment) {
            MomentComposer(model: model, mode: .post(.text))
                .sheetSize()
                .growsFrom(.newMoment, in: origins)
        }
        .sheet(item: $composing) { mode in
            MomentComposer(model: model, mode: mode)
                .sheetSize()
        }
        .mediaViewer(item: $viewing, store: model.media)
        .momentDeletion($deleting, by: model)
        .navigationDestination(item: $opened) { MomentPage(id: $0, model: model) }
        .failureAlert(model.failure, covered: composing != nil || opened != nil || app.isComposingMoment) { model.failure = nil }
    }

    private func row(@ViewBuilder content: () -> some View) -> some View {
        content()
            .activityCard()
            .frame(maxWidth: ActivityStyle.feedWidth)
            .padding(.horizontal, 16)
            .padding(.vertical, ActivityStyle.gap / 2)
            .frame(maxWidth: .infinity)
    }

    private func row(opening id: Moment.ID, @ViewBuilder content: () -> some View) -> some View {
        row(content: content)
            .contentShape(.rect)
            .onTapGesture { opened = id }
            .accessibilityElement(children: .contain)
            .accessibilityAction(named: Text("Show Comments")) { opened = id }
    }
}

private struct ComposerCard: View {
    let model: MomentsModel
    let compose: (MomentComposer.Start) -> Void
    @State private var rooms: [Game] = []
    @Environment(AppModel.self) private var app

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
            HStack(spacing: 8) {
                Button { compose(.photo) } label: {
                    Label { Text("Photo") } icon: { Image(systemName: "photo.fill").foregroundStyle(Theme.success) }
                }
                Button { compose(.game) } label: {
                    Label { Text("Game") } icon: { Image(systemName: "gamecontroller.fill").foregroundStyle(.tint) }
                }
                Menu {
                    if rooms.isEmpty {
                        Text("No Games to Play Together")
                    } else {
                        ForEach(rooms) { game in
                            Button(game.name) { Task { await app.play.playTogether(game.id) } }
                        }
                    }
                } label: {
                    Label { Text("Room") } icon: { Image(systemName: "person.2.fill").foregroundStyle(Theme.warning) }
                }
                .menuIndicator(.hidden)
                .accessibilityLabel(Text("Create Room"))
            }
            .buttonStyle(ActivityChipStyle(height: 36))
            .menuStyle(.button)
        }
        .padding(14)
        .findsGamesToPlayTogether($rooms)
    }
}
