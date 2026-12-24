import SwiftUI

extension View {
    func sectionSearch(text: Binding<String>) -> some View {
        #if os(iOS)
        searchable(text: text, placement: .navigationBarDrawer(displayMode: .automatic))
        #else
        searchable(text: text, placement: .toolbar)
        #endif
    }
}
