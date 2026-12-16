import PotooAppModel
import SwiftUI

struct RootView: View {
    @Bindable var model: AppModel
    @Environment(PlayersModel.self) private var players
    @Namespace private var sheetOrigins
    @State private var profileOrigin: Namespace.ID?

    var body: some View {
        @Bindable var play = model.play
        TabView(selection: $model.section) {
            Tab("Home", systemImage: "house.fill", value: AppSection.home) {
                GameStack(section: .home) {
                    HomeSection()
                }
                .environment(\.tabSection, .home)
            }
            Tab("Friends", systemImage: "person.2.fill", value: AppSection.friends) {
                FriendsSection()
                    .environment(\.tabSection, .friends)
            }
            .badge(model.friendsBadge)
            Tab("Moments", systemImage: "text.bubble.fill", value: AppSection.moments) {
                MomentsSection()
                    .environment(\.tabSection, .moments)
            }
            Tab("Library", systemImage: "square.grid.2x2.fill", value: AppSection.library) {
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
        .environment(\.sheetOrigins, sheetOrigins)
        .environment(\.profileOrigin, $profileOrigin)
        .sheet(isPresented: $model.isShowingMe) {
            MeSheet(identity: model.identity)
                .sheetSize()
                .growsFrom(.me(model.section), in: sheetOrigins)
        }
        .identitySheet(model.identity, isInFront: !model.isShowingMe)
        .friendProfile($model.friendProfile, from: $profileOrigin)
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

extension View {
    func sectionSearch(text: Binding<String>) -> some View {
        #if os(iOS)
        searchable(text: text, placement: .navigationBarDrawer(displayMode: .automatic))
        #else
        safeAreaBar(edge: .top) {
            SectionSearchField(text: text)
                .frame(maxWidth: 320)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
        }
        #endif
    }
}
