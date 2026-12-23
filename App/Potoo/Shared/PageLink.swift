import SwiftUI

extension EnvironmentValues {
    /// Pushes a page onto the stack the views here are on, as a navigation link does.
    @Entry var openPage: (OpenedPage) -> Void = { _ in }
}

/// A page a `PageLink` pushes, held until the page is gone.
struct OpenedPage: Hashable, Identifiable {
    let id = UUID()
    let view: AnyView

    static func == (lhs: OpenedPage, rhs: OpenedPage) -> Bool { lhs.id == rhs.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

extension View {
    /// Lets the `PageLink`s in this view push their pages. It goes around the page's form or
    /// list and its toolbar, inside its navigation stack; every `SettingsForm` has it.
    func pageLinks() -> some View {
        modifier(PageLinks())
    }
}

/// A link to a page, drawn as the platform draws navigation links, which a controller's A
/// follows too: a stop of the controller focus group around it (`controllerFocus`). Its page
/// (`pageLinks`) pushes the destination, which B goes back from (`controllerBack`).
struct PageLink<Label: View, Destination: View>: View {
    let isInBar: Bool
    @ViewBuilder let destination: () -> Destination
    @ViewBuilder let label: () -> Label
    @Environment(\.openPage) private var openPage

    /// `isInBar` for a link in the page's bar, which focus reaches by moving to it.
    init(isInBar: Bool = false, @ViewBuilder destination: @escaping () -> Destination, @ViewBuilder label: @escaping () -> Label) {
        self.isInBar = isInBar
        self.destination = destination
        self.label = label
    }

    var body: some View {
        NavigationLink(destination: { destination().controllerBack() }, label: label)
            .controllerFocus(isInBar: isInBar) { openPage(OpenedPage(view: AnyView(destination().controllerBack()))) }
    }
}

extension PageLink where Label == Text {
    init(_ title: LocalizedStringKey, @ViewBuilder destination: @escaping () -> Destination) {
        self.init(destination: destination) { Text(title) }
    }
}

private struct PageLinks: ViewModifier {
    @State private var opened: OpenedPage?

    func body(content: Content) -> some View {
        content
            .environment(\.openPage) { opened = $0 }
            .navigationDestination(item: $opened) { $0.view }
    }
}
