import PotooAppModel
import SwiftUI

/// A toolbar button whose sheet grows out of it and returns into it, the way the system's own
/// sheets leave their buttons on iPhone and iPad. The Mac presents its sheets as it always has.
enum SheetOrigin: Hashable {
    case me(AppSection)
    case addFriend
    case newGroup
    case newMoment
    case addGame
}

extension EnvironmentValues {
    /// The namespace the app's root shares, so a button in a section's toolbar and a sheet shown
    /// at the root name the same origin.
    @Entry var sheetOrigins: Namespace.ID?
    /// The section a view sits in, for what differs from tab to tab.
    @Entry var tabSection: AppSection?
}

extension ToolbarContent {
    /// Marks this toolbar item as where its sheet grows from.
    @ToolbarContentBuilder
    func sheetOrigin(_ origin: SheetOrigin?, in namespace: Namespace.ID?) -> some ToolbarContent {
        #if os(iOS)
        if let origin, let namespace {
            matchedTransitionSource(id: origin, in: namespace)
        } else {
            self
        }
        #else
        self
        #endif
    }
}

extension View {
    /// Lets this sheet grow out of the toolbar item marked with the same origin.
    @ViewBuilder
    func growsFrom(_ origin: SheetOrigin?, in namespace: Namespace.ID?) -> some View {
        #if os(iOS)
        if let origin, let namespace {
            navigationTransition(.zoom(sourceID: origin, in: namespace))
        } else {
            self
        }
        #else
        self
        #endif
    }
}
