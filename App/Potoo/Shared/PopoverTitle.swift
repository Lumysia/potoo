import SwiftUI

extension View {
    func popoverTitle(_ title: LocalizedStringKey) -> some View {
        #if os(macOS)
        navigationTitle(title)
            .toolbar(removing: .title)
            .safeAreaBar(edge: .top) {
                Text(title)
                    .font(.headline)
                    .accessibilityAddTraits(.isHeader)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 20)
                    .padding(.top, 16)
                    .padding(.bottom, 4)
            }
        #else
        navigationTitle(title)
            .toolbarTitleDisplayMode(.inline)
        #endif
    }
}
