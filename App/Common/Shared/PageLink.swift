import SwiftUI

extension EnvironmentValues {
    @Entry var openPage: (OpenedPage) -> Void = { _ in }
}

struct OpenedPage: Hashable, Identifiable {
    let id = UUID()
    let view: AnyView

    static func == (lhs: OpenedPage, rhs: OpenedPage) -> Bool { lhs.id == rhs.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

extension View {
    func pageLinks() -> some View {
        modifier(PageLinks())
    }
}

struct PageLink<Label: View, Destination: View>: View {
    let isInBar: Bool
    @ViewBuilder let destination: () -> Destination
    @ViewBuilder let label: () -> Label
    @Environment(\.openPage) private var openPage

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
