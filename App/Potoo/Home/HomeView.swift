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
    @Environment(AppModel.self) private var app

    init(model: HomeModel) {
        _model = State(initialValue: model)
    }

    var body: some View {
        content
            .navigationTitle("Home")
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
            ScrollView {
                VStack(alignment: .leading, spacing: 28) {
                    if !model.features.isEmpty {
                        Shelf {
                            ForEach(model.features) { feature in
                                FeatureCard(feature: feature, actions: actions)
                                    .fillingShelf(among: model.features.count)
                            }
                        }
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
                    if !model.otherFriends.isEmpty {
                        Shelf("Friends") {
                            ForEach(model.otherFriends) { row in
                                FriendButton(row: row)
                            }
                        }
                    }
                }
                .padding(.vertical, 8)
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
    static let margin: CGFloat = 16
    static let spacing: CGFloat = 12
    static let narrowestCard: CGFloat = 340
    static let widestCard: CGFloat = 560
}

private extension View {
    /// Sizes a card to share its shelf with the others: the whole row on a phone, then as many
    /// side by side as stay at least `ShelfMetrics.narrowestCard` wide. Fewer cards than would
    /// fit take the room of the missing ones, up to `ShelfMetrics.widestCard`, so two games
    /// fill a Mac window's row instead of leaving a third of it empty.
    func fillingShelf(among cards: Int) -> some View {
        containerRelativeFrame(.horizontal) { row, _ in
            let fitting = ((row + ShelfMetrics.spacing) / (ShelfMetrics.narrowestCard + ShelfMetrics.spacing)).rounded(.down)
            let count = max(1, min(fitting, CGFloat(cards)))
            return min((row - ShelfMetrics.spacing * (count - 1)) / count, ShelfMetrics.widestCard)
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
    @Environment(AppModel.self) private var app

    var body: some View {
        let person = row.person
        Button {
            app.open(.friend(PersonID(person.id.description)))
        } label: {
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
