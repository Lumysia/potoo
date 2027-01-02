import PotooAppModel
import SwiftUI

enum SheetOrigin: Hashable {
    case me(AppSection)
    case addFriend
    case newGroup
    case newMoment
    case buildHosts
    case playingNow
    case call
    case picture
}

extension EnvironmentValues {
    @Entry var sheetOrigins: Namespace.ID?
    @Entry var tabSection: AppSection?
    @Entry var pictureOrigin: Namespace.ID?
    @Entry var profileOrigin: Binding<Namespace.ID?>?
}

extension ToolbarContent {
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
    func sheetOrigin(_ origin: SheetOrigin?, in namespace: Namespace.ID?) -> some View {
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

    func pictureOrigin(size: CGFloat) -> some View {
        modifier(PictureOrigin(size: size))
    }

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
