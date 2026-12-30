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
        .gameConfirmations($model.confirming)
        .choicePanelHost()
        .environment(\.sheetOrigins, sheetOrigins)
        .environment(\.profileOrigin, $profileOrigin)
        .environment(\.hasRoomForPopovers, width == .regular)
        .takesReports()
        .presentedSheet(of: model, hasRoomForPopovers: width == .regular, profileOrigin: $profileOrigin)
        #if os(iOS)
        .onChange(of: play.overlay?.id) { InGameOverlayWindow.shared.show(play.overlay, app: model, players: players) }
        #endif
        .launchFeedback(play, inFront: model.presented == nil)
        .connectionTestQuestion(model.connectionTestAnswers, inFront: model.presented == nil)
        .presentationWindow()
    }

    #if os(iOS)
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
