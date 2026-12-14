import SwiftUI

extension View {
    /// A row's actions as swipe actions where lists swipe, and as its context menu everywhere, so
    /// they are reachable with a pointer, a keyboard and VoiceOver too.
    func rowActions<Actions: View>(@ViewBuilder _ actions: () -> Actions) -> some View {
        let actions = actions()
        return swipeActions { actions }
            .contextMenu { actions }
    }
}
