import PotooAppModel
import SwiftUI

struct RootView: View {
    @Bindable var model: AppModel
    @Environment(PlayersModel.self) private var players

    var body: some View {
        @Bindable var play = model.play
        TabView(selection: $model.section) {
            Tab("Library", systemImage: "square.grid.2x2.fill", value: AppSection.library) {
                NavigationStack(path: $model.libraryPath) {
                    LibraryView(model: model.library)
                        .toolbar {
                            ToolbarItem(placement: .playerButton) { PlayerButton() }
                        }
                }
            }
            Tab("Friends", systemImage: "person.2.fill", value: AppSection.friends) {
                FriendsSection()
            }
            .badge(model.friendsBadge)
            Tab("Moments", systemImage: "text.bubble.fill", value: AppSection.moments) {
                MomentsSection()
            }
            Tab("Me", systemImage: "person.crop.circle", value: AppSection.me) {
                NavigationStack {
                    MeView(identity: model.identity)
                }
            }
        }
        .tabViewStyle(.sidebarAdaptable)
        .sheet(isPresented: Binding(get: { model.identity.step != nil }, set: { if !$0 { model.identity.cancel() } })) {
            IdentitySheet(model: model.identity)
                .sheetSize()
        }
        .friendProfile($model.friendProfile)
        .sheet(item: Binding(get: { play.panel }, set: { if $0 == nil { play.closePanel() } })) { panel in
            PlayPanelView(panel: panel, play: play)
                .sheetSize()
        }
        #if os(iOS)
        .onChange(of: play.overlay?.id) { InGameOverlayWindow.shared.show(play.overlay, app: model, players: players) }
        #endif
        .launchFeedback(play, inFront: play.panel == nil)
    }
}

private extension ToolbarItemPlacement {
    static var playerButton: ToolbarItemPlacement {
        #if os(macOS)
        .navigation
        #else
        .topBarLeading
        #endif
    }
}
