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
                        case .playRecord(let title):
                            PlayRecordPage(model: app.detail(of: title))
                        case .scores(let title):
                            ScoresPage(model: app.detail(of: title).scores)
                        case .installOptions(let title):
                            InstallOptionsView(model: app.installOptions(of: title))
                        case .gameSettings(let title):
                            SettingsView(model: app.settings(for: title))
                        }
                    }
                    .toolbarTitleDisplayMode(.inline)
                    .controllerBack()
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
    /// What a cover and a game's menu do anywhere in the app: play, ask before installing or
    /// removing, or open the game's page in the section shown now.
    init(app: AppModel) {
        self.init(
            play: { title in Task { await app.play.play(title) } },
            install: app.confirmInstall,
            stop: app.confirmStop,
            remove: app.confirmRemoval,
            showDetail: { title in
                app.library.select(title)
                app.push(.game(title))
            },
            showSettings: { title, pane in app.showGameSettings(title, pane: pane) },
            bringForward: { Task { await app.play.bringForward() } },
            quit: app.confirmQuit,
            showRoom: { room in Task { await app.play.showRoom(room) } },
            now: app.play.now
        )
    }
}
