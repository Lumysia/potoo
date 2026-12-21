#if os(iOS)
import GameController
#endif
import PotooAppModel
import SwiftUI

struct RootView: View {
    @Bindable var model: AppModel
    @Environment(PlayersModel.self) private var players
    @Namespace private var sheetOrigins
    @State private var profileOrigin: Namespace.ID?
    @State private var choices: ChoiceList?

    var body: some View {
        @Bindable var play = model.play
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
        #if os(iOS)
        .tabBarMinimizeBehavior(.onScrollDown)
        #endif
        .focusedSceneValue(model)
        .controllerCommands(switchSection)
        #if os(iOS)
        .background { PointerWatcher().accessibilityHidden(true) }
        .handlesGameControllerEvents(matching: .gamepad)
        .onChange(of: play.now?.isRunning == true, initial: true) { _, running in
            ControllerInput.shared.isGameInFront = running
        }
        #endif
        .gameConfirmations($model.confirming)
        .choicePanel($choices)
        .environment(\.showChoices) { choices = $0 }
        .environment(\.sheetOrigins, sheetOrigins)
        .environment(\.profileOrigin, $profileOrigin)
        .sheet(isPresented: $model.isShowingMe) {
            MeSheet(identity: model.identity)
                .sheetSize()
                .growsFrom(.me(model.section), in: sheetOrigins)
        }
        .identitySheet(model.identity, isInFront: !model.isShowingMe)
        .friendProfile($model.friendProfile, from: $profileOrigin, closed: model.profileClosed)
        .sheet(item: Binding(get: { play.panel }, set: { if $0 == nil { play.closePanel() } })) { panel in
            PlayPanelView(panel: panel, play: play)
                .sheetSize()
        }
        #if os(macOS)
        .sheet(item: $model.gameSettings) { request in
            GameSettingsSheet(request: request, app: model)
                .inputLayer()
        }
        #endif
        #if os(iOS)
        .onChange(of: play.overlay?.id) { InGameOverlayWindow.shared.show(play.overlay, app: model, players: players) }
        #endif
        .launchFeedback(play, inFront: play.panel == nil)
    }

    private func switchSection(_ command: InputCommand) -> Bool {
        switch command {
        case .previousSection: model.open(.section(model.section.neighbour(-1)))
        case .nextSection: model.open(.section(model.section.neighbour(1)))
        default: return false
        }
        return true
    }
}
