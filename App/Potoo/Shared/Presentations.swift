import PotooAppModel
import SwiftUI

extension View {
    func presentsSheet<Item: Identifiable, Page: View>(item: Binding<Item?>, onDismiss: (() -> Void)? = nil, @ViewBuilder content: @escaping (Item) -> Page) -> some View {
        modifier(SheetGate(item: item, onDismiss: onDismiss, page: content))
    }

    func presentsSheet<Page: View>(isPresented: Binding<Bool>, onDismiss: (() -> Void)? = nil, @ViewBuilder content: @escaping () -> Page) -> some View {
        presentsSheet(item: Binding(get: { isPresented.wrappedValue ? OnlyPage.page : nil }, set: { isPresented.wrappedValue = $0 != nil }), onDismiss: onDismiss) { _ in
            content()
        }
    }

    func presentsPopover<Page: View>(isPresented: Binding<Bool>, arrowEdge: Edge, @ViewBuilder content: @escaping () -> Page) -> some View {
        modifier(PopoverGate(isPresented: isPresented, arrowEdge: arrowEdge, page: content))
    }
}

private enum OnlyPage: Identifiable {
    case page

    var id: Self { self }
}

private struct SheetGate<Item: Identifiable, Page: View>: ViewModifier {
    @Binding var item: Item?
    let onDismiss: (() -> Void)?
    let page: (Item) -> Page
    @State private var gate = PresentationGate()

    func body(content: Content) -> some View {
        content.sheet(item: Binding(get: { gate.shown(item) }, set: { if $0 == nil, gate.takesSystemClose() { item = nil } }), onDismiss: {
            gate.left()
            onDismiss?()
        }) { shown in
            page(shown)
                .leavesPresentation(closesOnTouchesOutside: false) {
                    if gate.leaves(shown.id, asked: item?.id) { item = nil }
                }
        }
    }
}

private struct PopoverGate<Page: View>: ViewModifier {
    @Binding var isPresented: Bool
    let arrowEdge: Edge
    let page: () -> Page
    @State private var gate = PresentationGate()
    @Environment(\.presentationOnScreen) private var onScreen

    func body(content: Content) -> some View {
        content.popover(isPresented: Binding(get: { gate.shown(isPresented) }, set: { if !$0, gate.takesSystemClose() { isPresented = false } }), arrowEdge: arrowEdge) {
            page()
                .leavesPresentation(closesOnTouchesOutside: true) {
                    if gate.leaves(true, asked: isPresented) { isPresented = false }
                }
                .onAppear { onScreen.wrappedValue = .popover }
                .onDisappear {
                    gate.left()
                    onScreen.wrappedValue = nil
                }
        }
    }
}

private extension View {
    @ViewBuilder
    func leavesPresentation(closesOnTouchesOutside: Bool, _ leaves: @escaping () -> Void) -> some View {
        #if os(iOS)
        background { PresentationWatcher(closesOnTouchesOutside: closesOnTouchesOutside, leaves: leaves) }
        #else
        self
        #endif
    }
}

#if os(iOS)
@MainActor
enum PresentationTouches {
    fileprivate static let watchers = NSHashTable<PresentationWatcher.Watcher>.weakObjects()

    static func touched(at point: CGPoint, in window: UIWindow) {
        for watcher in watchers.allObjects {
            watcher.touched(at: point, in: window)
        }
    }
}

private struct PresentationWatcher: UIViewControllerRepresentable {
    let closesOnTouchesOutside: Bool
    let leaves: () -> Void

    func makeUIViewController(context: Context) -> Watcher {
        Watcher()
    }

    func updateUIViewController(_ watcher: Watcher, context: Context) {
        watcher.closesOnTouchesOutside = closesOnTouchesOutside
        watcher.leaves = leaves
        watcher.close = context.environment.dismiss
    }

    final class Watcher: UIViewController {
        var closesOnTouchesOutside = false
        var leaves: () -> Void = {}
        var close: DismissAction?
        private var isClosing = false

        override func loadView() {
            view = UIView()
            view.isUserInteractionEnabled = false
        }

        private var page: UIViewController? {
            var page: UIViewController = self
            while let parent = page.parent { page = parent }
            return page.presentingViewController == nil ? nil : page
        }

        override func viewWillAppear(_ animated: Bool) {
            super.viewWillAppear(animated)
            PresentationTouches.watchers.add(self)
        }

        override func viewWillDisappear(_ animated: Bool) {
            super.viewWillDisappear(animated)
            guard let page, page.isBeingDismissed else { return }
            if let coordinator = page.transitionCoordinator, coordinator.isInteractive {
                coordinator.notifyWhenInteractionChanges { [weak self] context in
                    if !context.isCancelled { self?.leaves() }
                }
            } else {
                leaves()
            }
        }

        override func viewDidDisappear(_ animated: Bool) {
            super.viewDidDisappear(animated)
            PresentationTouches.watchers.remove(self)
        }

        func touched(at point: CGPoint, in window: UIWindow) {
            guard closesOnTouchesOutside, !isClosing, let page, page.view.window === window, page.presentedViewController == nil, !page.isBeingDismissed,
                  page.modalPresentationStyle == .popover,
                  page.presentingViewController?.traitCollection.horizontalSizeClass == .regular,
                  window.hitTest(point, with: nil)?.isDescendant(of: page.view) != true else { return }
            isClosing = true
            close?()
        }
    }
}
#endif
