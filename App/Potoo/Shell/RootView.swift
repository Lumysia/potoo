import PotooAppModel
import SwiftUI

struct RootView: View {
    @Bindable var model: AppModel
    @Environment(PlayersModel.self) private var players

    var body: some View {
        @Bindable var play = model.play
        @Bindable var search = model.search
        TabView(selection: $model.section) {
            Tab("Home", systemImage: "house.fill", value: AppSection.home) {
                GameStack(section: .home) {
                    HomeSection()
                }
            }
            Tab("Friends", systemImage: "person.2.fill", value: AppSection.friends) {
                FriendsSection()
            }
            .badge(model.friendsBadge)
            Tab("Moments", systemImage: "text.bubble.fill", value: AppSection.moments) {
                MomentsSection()
            }
            Tab("Library", systemImage: "square.grid.2x2.fill", value: AppSection.library) {
                GameStack(section: .library) {
                    LibraryView(model: model.library)
                }
            }
            Tab(value: AppSection.search, role: .search) {
                GameStack(section: .search) {
                    SearchView(model: search)
                }
            }
        }
        .tabViewStyle(.tabBarOnly)
        .searchable(text: $search.text, prompt: Text("Games and Friends"))
        .sheet(isPresented: $model.isShowingMe) {
            MeSheet(identity: model.identity)
                .sheetSize()
        }
        .identitySheet(model.identity, isInFront: !model.isShowingMe)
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
