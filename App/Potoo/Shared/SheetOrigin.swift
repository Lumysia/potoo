import PotooAppModel
import SwiftUI

/// What a sheet grows out of and returns into on iPhone and iPad, the way the system's own
/// sheets leave what was tapped: a toolbar button, or the picture of a person or a group. The
/// Mac presents its sheets as it always has.
enum SheetOrigin: Hashable {
    case me(AppSection)
    case addFriend
    case newGroup
    case newMoment
    case addGame
    case picture
}

extension EnvironmentValues {
    /// The namespace the app's root shares, so a button in a section's toolbar and a sheet shown
    /// at the root name the same origin.
    @Entry var sheetOrigins: Namespace.ID?
    /// The section a view sits in, for what differs from tab to tab.
    @Entry var tabSection: AppSection?
    /// The namespace of the button around a picture, so the picture is what the button's sheet
    /// grows from.
    @Entry var pictureOrigin: Namespace.ID?
    /// Where the app's root keeps which picture the person's page it shows grows from.
    @Entry var profileOrigin: Binding<Namespace.ID?>?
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
    /// Marks this round picture as where the sheet of the button around it grows from.
    func pictureOrigin(size: CGFloat) -> some View {
        modifier(PictureOrigin(size: size))
    }

    /// Lets this sheet grow out of the toolbar item or picture marked with the same origin.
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

private struct PictureOrigin: ViewModifier {
    let size: CGFloat
    @Environment(\.pictureOrigin) private var origin

    func body(content: Content) -> some View {
        #if os(iOS)
        if let origin {
            content.matchedTransitionSource(id: SheetOrigin.picture, in: origin) { $0.clipShape(.rect(cornerRadius: size / 2)) }
        } else {
            content
        }
        #else
        content
        #endif
    }
}
