import PotooAppModel
import SwiftUI

enum SheetOrigin: Hashable {
    case me(AppSection)
    case chatAvatar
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
