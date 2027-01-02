import PotooAppModel
import SwiftUI

struct RootView: View {
    @Bindable var model: AppModel
    @Environment(PlayersModel.self) private var players
    @Environment(\.horizontalSizeClass) private var width
    @Namespace private var sheetOrigins
    @State private var profileOrigin: Namespace.ID?

    var body: some View {
        let play = model.play
        TabView(selection: $model.section) {
            Tab(AppSection.home.title, systemImage: AppSection.home.systemImage, value: AppSection.home) {
                GameStack(section: .home) {
                    HomeSection()
                }
                .environment(\.tabSection, .home)
            }
            Tab(AppSection.friends.title, systemImage: AppSection.friends.systemImage, value: AppSection.friends) {
                FriendsSection()
                    .environment(\.tabSection, .friends)
            }
            .badge(model.friendsBadge)
            Tab(AppSection.activity.title, systemImage: AppSection.activity.systemImage, value: AppSection.activity) {
                ActivitySection()
                    .environment(\.tabSection, .activity)
            }
            Tab(AppSection.library.title, systemImage: AppSection.library.systemImage, value: AppSection.library) {
                GameStack(section: .library) {
                    LibraryView(model: model.library)
                }
                .environment(\.tabSection, .library)
            }
        }
        .tabViewStyle(.tabBarOnly)
        .environment(\.isInTab, true)
        #if os(iOS)
        .tabBarMinimizeBehavior(.onScrollDown)
        .roomAccessory(section: model.section)
        #endif
        .focusedSceneValue(model)
        .controllerCommands(switchSection)
        #if os(iOS)
        .background { WindowInput().accessibilityHidden(true) }
        .onChange(of: play.now?.isRunning == true, initial: true) { _, running in follow(running: running) }
        #endif
        .overlay(alignment: .top) {
            if let calls = model.calls { IncomingCallBar(calls: calls) }
        }
        .gameConfirmations($model.confirming)
        .choicePanelHost()
        .environment(\.sheetOrigins, sheetOrigins)
        .environment(\.profileOrigin, $profileOrigin)
        .environment(\.hasRoomForPopovers, width == .regular)
        .presentedSheet(of: model, hasRoomForPopovers: width == .regular, profileOrigin: $profileOrigin)
        #if os(iOS)
        .onChange(of: isTalkedInGame) { _, isTalking in SpeakingFacesWindow.shared.show(isTalking, app: model, players: players) }
        .onChange(of: play.overlay?.id) { InGameOverlayWindow.shared.show(play.overlay, app: model, players: players) }
        #endif
        .launchFeedback(play, inFront: model.presented == nil)
        .callFailure(model.calls, inFront: model.presented == nil && !coversWithGame && model.calls?.watching == nil)
        .addingFailure(of: model.gameFiles, inFront: model.presented == nil && !coversWithGame)
        .connectionTestQuestion(model.connectionTestAnswers, inFront: model.presented == nil)
        .presentationWindow()
    }

    /// An alert would lie over the game, so it waits for the in-game menu or the game's end.
    private var coversWithGame: Bool {
        #if os(iOS)
        model.play.now?.isRunning == true
        #else
        false
        #endif
    }

    #if os(iOS)
    /// Whether another player talks while nothing but the game is on screen.
    private var isTalkedInGame: Bool {
        guard let calls = model.calls, model.play.now?.isRunning == true, model.play.overlay == nil else { return false }
        return calls.company.talking.contains { !model.isMe($0) }
    }

    private func follow(running: Bool) {
        guard running else {
            ControllerInput.shared.openingGameMenu = nil
            return
        }
        let play = model.play
        ControllerInput.shared.openingGameMenu = { Task { await play.openOverlay() } }
    }
    #endif

    private func switchSection(_ command: InputCommand) -> Bool {
        switch command {
        case .previousSection: model.open(.section(model.section.neighbour(-1)))
        case .nextSection: model.open(.section(model.section.neighbour(1)))
        default: return false
        }
        return true
    }
}
