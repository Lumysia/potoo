import PotooAppModel
import SwiftUI

struct RootView: View {
    @Bindable var model: AppModel

    var body: some View {
        @Bindable var play = model.play
        TabView(selection: $model.section) {
            Tab("Library", systemImage: "square.grid.2x2.fill", value: AppSection.library) {
                NavigationStack(path: $model.libraryPath) {
                    LibraryView(model: model.library)
                }
            }
        }
        .tabViewStyle(.sidebarAdaptable)
        .sheet(item: Binding(get: { play.panel }, set: { if $0 == nil { play.closePanel() } })) { panel in
            PlayPanelView(panel: panel, play: play)
        }
        .launchPrompts(play.prompts)
        .failureAlert($play.failure)
        .environment(model)
    }
}
