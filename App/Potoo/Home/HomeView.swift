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
    @State private var isHeroUnderToolbar = true
    @Environment(AppModel.self) private var app

    init(model: HomeModel) {
        _model = State(initialValue: model)
    }

    var body: some View {
        content
            .navigationTitle("Home")
            #if os(macOS)
            .toolbar(removing: .title)
            #else
            .toolbarColorScheme(hasHero && isHeroUnderToolbar ? .dark : nil, for: .navigationBar)
            #endif
            .installConfirmation($confirmingInstall)
            .task { await model.follow() }
    }

    private var hasHero: Bool { !model.features.isEmpty }

    @ViewBuilder
    private var content: some View {
        if !model.library.isLoaded {
            ProgressView()
        } else if model.library.games.isEmpty {
            NoGamesYet()
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: 32) {
                    if hasHero {
                        HeroCarousel(features: model.features, actions: actions)
                    }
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
                }
                .padding(.bottom, 24)
            }
            .ignoresSafeArea(edges: hasHero ? .top : [])
            .scrollEdgeEffectHidden(hasHero, for: .top)
            .onScrollGeometryChange(for: Bool.self) { geometry in
                geometry.contentOffset.y + geometry.contentInsets.top < geometry.containerSize.height * HeroCarousel.heightFraction * 0.6
            } action: { _, underToolbar in
                isHeroUnderToolbar = underToolbar
            }
        }
    }

    private var actions: GameActions {
        GameActions(app: app, confirmingInstall: $confirmingInstall)
    }
}

/// A titled row that scrolls sideways, as Home's sections are.
private struct Shelf<Content: View>: View {
    let title: LocalizedStringKey
    @ViewBuilder let content: Content

    init(_ title: LocalizedStringKey, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title)
                .font(.title2.bold())
                .accessibilityAddTraits(.isHeader)
                .padding(.horizontal)
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: 16) {
                    content
                }
                .scrollTargetLayout()
                .padding(.horizontal)
            }
            .scrollTargetBehavior(.viewAligned)
            .scrollIndicators(.hidden)
        }
    }
}

/// A recently played game, its cover alone as in Apple's Games: the player knows the game.
private struct ContinuePlayingCover: View {
    let game: Game
    let actions: GameActions
    @ScaledMetric(relativeTo: .largeTitle) private var side = Self.baseSide

    var body: some View {
        CoverButton(game: game, primary: actions, showsBadge: false)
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
            Button {
                app.open(.friend(PersonID(person.id.description)))
            } label: {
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
                    .buttonStyle(.glassProminent)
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
