import PotooAppModel
import SwiftUI

struct RootView: View {
    @Bindable var model: AppModel

    var body: some View {
        TabView(selection: $model.section) {
            Tab("Library", systemImage: "square.grid.2x2.fill", value: AppSection.library) {
                NavigationStack {
                    LibraryView(model: model.library)
                }
            }
        }
        .tabViewStyle(.sidebarAdaptable)
    }
}
