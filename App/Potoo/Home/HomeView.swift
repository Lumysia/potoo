import PotooAppModel
import PotooInterface
import SwiftUI

struct HomeSection: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        HomeView(model: app.home(on: app.identity.burrow))
            .id(app.identity.burrow.map(ObjectIdentifier.init))
    }
}

private struct HomeView: View {
    @State private var model: HomeModel
    @State private var confirmingInstall: Game?
    @State private var selection: TitleID?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(AppModel.self) private var app

    init(model: HomeModel) {
        _model = State(initialValue: model)
    }

    var body: some View {
        content
            .navigationTitle(model.features.isEmpty ? Text("Home") : Text(""))
            .toolbarTitleDisplayMode(.inline)
            .meButton()
            .installConfirmation($confirmingInstall)
            .task { await model.follow() }
    }

    @ViewBuilder
    private var content: some View {
        if !model.library.isLoaded {
            ProgressView()
        } else if model.library.games.isEmpty {
            NoGamesYet()
        } else {
            GeometryReader { proxy in
                let features = model.features
                let index = features.firstIndex { $0.id == selection } ?? 0
                let isShort = FeatureCarousel.isShort(proxy.size)
                ScrollView {
                    VStack(alignment: .leading, spacing: 32) {
                        if !features.isEmpty {
                            VStack(spacing: 18) {
                                #if os(macOS)
                                FeaturePosition(index: index, count: features.count)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(.horizontal, ShelfMetrics.margin)
                                #endif
                                FeatureCarousel(features: features, index: index, selection: $selection,
                                                actions: actions, size: proxy.size)
                            }
                            .frame(minHeight: isShort ? proxy.size.height + proxy.safeAreaInsets.bottom : proxy.size.height * 0.7,
                                   alignment: isShort ? .top : .center)
                        } else {
                            Button("Library", systemImage: "square.grid.2x2") { app.open(.section(.library)) }
                                .buttonStyle(.glass)
                                .padding(.horizontal, ShelfMetrics.margin)
                        }
                        shelves
                    }
                    .padding(.vertical, 12)
                }
                .background {
                    if !features.isEmpty {
                        ZStack {
                            GameAtmosphere(game: features[index].game)
                                .id(features[index].id)
                                .transition(.opacity)
                        }
                        .animation(reduceMotion ? nil : .easeInOut(duration: 0.38), value: features[index].id)
                        .ignoresSafeArea()
                    }
                }
                .onChange(of: features.map(\.id)) { _, ids in
                    if let selection, !ids.contains(selection) { self.selection = ids.first }
                }
                #if os(iOS)
                .toolbar {
                    if !features.isEmpty {
                        ToolbarItem(placement: .topBarLeading) {
                            FeaturePosition(index: index, count: features.count)
                                .fixedSize()
                        }
                        .sharedBackgroundVisibility(.hidden)
                    }
                }
                #endif
            }
        }
    }

    @ViewBuilder
    private var shelves: some View {
        if !model.continuePlaying.isEmpty {
            Shelf("Continue Playing") {
                ForEach(model.continuePlaying) { game in
                    ContinuePlayingCover(game: game, actions: actions)
                }
            }
        }
        if !model.friendsPlaying.isEmpty {
            Shelf("Friends Playing Now") {
                ForEach(model.friendsPlaying) { activity in
                    FriendPlayingCard(activity: activity)
                }
            }
        }
        if !model.otherFriends.isEmpty {
            Shelf("Friends") {
                ForEach(model.otherFriends) { row in
                    FriendButton(row: row)
                }
            }
        }
    }

    private var actions: GameActions {
        GameActions(app: app, confirmingInstall: $confirmingInstall)
    }
}

/// A row that scrolls sideways, under its title when it has one, as each of Home's sections is.
/// Whatever lies past the edge shows there, which is how the row says there is more.
private struct Shelf<Content: View>: View {
    let title: LocalizedStringKey?
    @ViewBuilder let content: Content

    init(_ title: LocalizedStringKey? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let title {
                Text(title)
                    .font(.title2.bold())
                    .accessibilityAddTraits(.isHeader)
                    .padding(.horizontal, ShelfMetrics.margin)
            }
            ScrollView(.horizontal) {
                HStack(alignment: .top, spacing: ShelfMetrics.spacing) {
                    content
                }
                .scrollTargetLayout()
            }
            .safeAreaPadding(.horizontal, ShelfMetrics.margin)
            .scrollTargetBehavior(.viewAligned)
            .scrollIndicators(.hidden)
        }
    }
}

private enum ShelfMetrics {
    static let margin: CGFloat = 24
    static let spacing: CGFloat = 12
}

/// A recently played game, its cover alone as in Apple's Games: the player knows the game.
private struct ContinuePlayingCover: View {
    let game: Game
    let actions: GameActions
    @ScaledMetric(relativeTo: .largeTitle) private var side = Self.baseSide

    var body: some View {
        CoverButton(game: game, primary: actions)
            .frame(width: side)
            .coverTransitionSource(game.id)
            .contextMenu { GameMenu(game: game, primary: actions) }
    }

    private static var baseSide: CGFloat {
        #if os(macOS)
        120
        #else
        100
        #endif
    }
}

private struct FriendPlayingCard: View {
    let activity: FriendPlaying
    @Environment(AppModel.self) private var app

    var body: some View {
        let person = activity.row.person
        VStack(spacing: 8) {
            ProfileButton(person: PersonID(person.id.description)) {
                VStack(spacing: 6) {
                    PersonAvatarView(person: person, size: 56, showsPresence: true)
                    Text(verbatim: person.displayName)
                        .font(.headline)
                        .lineLimit(1)
                    Text(doing)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .lineLimit(2, reservesSpace: true)
                }
                .frame(maxWidth: .infinity)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            if let room = activity.row.room, activity.canJoin {
                Button("Join") { app.open(.join(room.pass)) }
                    .buttonStyle(.borderedProminent)
                    .buttonBorderShape(.capsule)
                    .accessibilityLabel(Text("Join \(person.displayName)’s Room"))
            }
        }
        .frame(width: 150)
        .padding(12)
        .background(.fill.quaternary, in: .rect(cornerRadius: 20, style: .continuous))
    }

    private var doing: String {
        if let game = activity.row.person.playingGame {
            return String(localized: "Playing \(game)")
        }
        return String(localized: "Room open for \(activity.row.room?.pass.gameName ?? "")")
    }
}

/// A friend as Home's row shows them: their picture and name, opening their page.
private struct FriendButton: View {
    let row: FriendRow

    var body: some View {
        let person = row.person
        ProfileButton(person: PersonID(person.id.description)) {
            VStack(spacing: 6) {
                PersonAvatarView(person: person, size: 64, showsPresence: true)
                Text(verbatim: person.displayName)
                    .font(.caption)
                    .lineLimit(1)
            }
            .frame(width: 76)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }
}
