import PotooAppModel
import PotooInterface
import SwiftUI

/// A section's navigation stack of game pages. A cover tapped on iPhone and iPad zooms into the
/// page it opens.
struct GameStack<Root: View>: View {
    let section: AppSection
    @ViewBuilder let root: Root
    @Environment(AppModel.self) private var app
    @Namespace private var covers

    var body: some View {
        NavigationStack(path: Binding(get: { app.paths[section] ?? [] }, set: { app.paths[section] = $0 })) {
            root
                .navigationDestination(for: LibraryDestination.self) { destination in
                    Group {
                        switch destination {
                        case .game(let title):
                            GameDetailView(model: app.detail(of: title))
                                #if os(iOS)
                                .navigationTransition(.zoom(sourceID: title, in: covers))
                                #endif
                        case .installOptions(let title):
                            InstallOptionsView(model: app.installOptions(of: title))
                        case .gameSettings(let title):
                            SettingsView(model: app.settings(for: title))
                        case .workshop(let title):
                            WorkshopView(model: app.workshop(for: title))
                        }
                    }
                    .toolbarTitleDisplayMode(.inline)
                }
        }
        .environment(\.coverTransitions, covers)
    }
}

extension EnvironmentValues {
    @Entry var coverTransitions: Namespace.ID?
}

extension View {
    /// Marks a game's cover as where its page zooms in from.
    func coverTransitionSource(_ title: TitleID, shape: RoundedRectangle = .init(cornerRadius: GameCover.defaultRadius, style: .continuous)) -> some View {
        modifier(CoverTransitionSource(title: title, shape: shape))
    }
}

private struct CoverTransitionSource: ViewModifier {
    let title: TitleID
    let shape: RoundedRectangle
    @Environment(\.coverTransitions) private var covers

    func body(content: Content) -> some View {
        #if os(iOS)
        if let covers {
            content.matchedTransitionSource(id: title, in: covers) { source in
                source.background(.clear).clipShape(shape)
            }
        } else {
            content
        }
        #else
        content
        #endif
    }
}

extension GameActions {
    /// What a cover and a game's menu do anywhere in the app: play, ask before installing, or
    /// open the game's page in the section shown now.
    init(app: AppModel, confirmingInstall: Binding<Game?>) {
        self.init(
            play: { title in Task { await app.play.play(title) } },
            install: { title in confirmingInstall.wrappedValue = app.library.games.first { $0.id == title } },
            showDetail: { title in app.push(.game(title)) }
        )
    }
}

extension View {
    /// Asks before installing a game, which can take a while and much space.
    func installConfirmation(_ game: Binding<Game?>) -> some View {
        modifier(InstallConfirmation(game: game))
    }
}

private struct InstallConfirmation: ViewModifier {
    @Binding var game: Game?
    @Environment(AppModel.self) private var app
    @State private var failure: Reason?

    func body(content: Content) -> some View {
        content
            .confirmationDialog(
                game.map { Text("Install \($0.name) on This Device?") } ?? Text(verbatim: ""),
                isPresented: Binding(get: { game != nil }, set: { if !$0 { game = nil } }),
                titleVisibility: .visible,
                presenting: game
            ) { game in
                AsyncButton("Install") { failure = await app.library.install(game.id) }
            }
            .failureAlert($failure)
    }
}
