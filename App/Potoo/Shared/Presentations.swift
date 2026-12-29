import PotooAppModel
import SwiftUI

extension View {
    func presentsSheet<Item: Identifiable, Page: View>(item: Binding<Item?>, onDismiss: (() -> Void)? = nil, @ViewBuilder content: @escaping (Item) -> Page) -> some View {
        modifier(SheetPresenting(item: item, onDismiss: onDismiss, page: content))
    }

    func presentsSheet<Page: View>(isPresented: Binding<Bool>, onDismiss: (() -> Void)? = nil, @ViewBuilder content: @escaping () -> Page) -> some View {
        presentsSheet(item: Binding(get: { isPresented.wrappedValue ? OnlyPage.page : nil }, set: { isPresented.wrappedValue = $0 != nil }), onDismiss: onDismiss) { _ in
            content()
        }
    }

    func presentsPopover<Page: View>(isPresented: Binding<Bool>, arrowEdge: Edge, @ViewBuilder content: @escaping () -> Page) -> some View {
        modifier(PopoverPresenting(isPresented: isPresented, arrowEdge: arrowEdge, page: content))
    }

    func asksAfterPages<Item>(_ item: Binding<Item?>, _ list: @escaping (Item) -> ChoiceList) -> some View {
        modifier(QuestionPresenting(item: item, list: list))
    }

    func presentationWindow() -> some View {
        modifier(PresentationWindow())
    }
}

extension EnvironmentValues {
    @Entry var presentationLevel: ObjectIdentifier? = nil
}

private enum OnlyPage: Identifiable {
    case page

    var id: Self { self }
}

private final class WindowLevel {}

private struct PresentationWindow: ViewModifier {
    @State private var level = WindowLevel()

    func body(content: Content) -> some View {
        content.environment(\.presentationLevel, ObjectIdentifier(level))
    }
}

private final class Presenter {
    #if os(iOS)
    weak var page: PageWatcher?
    #endif

    func shows<Item>(_ wanted: Item?, at level: ObjectIdentifier?) -> Item? {
        wanted == nil ? nil : front(at: level).shows(wanted)
    }

    func shows(_ wanted: Bool, at level: ObjectIdentifier?) -> Bool {
        wanted && front(at: level).shows(wanted)
    }

    private func front(at level: ObjectIdentifier?) -> PresentationFront {
        #if os(iOS)
        return PresentationPages.shared.front(of: self, at: level)
        #else
        return .clear
        #endif
    }

    func takesSystemClose(at level: ObjectIdentifier?) -> Bool {
        #if os(iOS)
        return front(at: level).takesSystemClose
        #else
        return true
        #endif
    }

    func systemDismissal(_ dismissed: (() -> Void)?) -> (() -> Void)? {
        #if os(iOS)
        return { PresentationPages.shared.changed() }
        #else
        return dismissed
        #endif
    }
}

private struct SheetPresenting<Item: Identifiable, Page: View>: ViewModifier {
    @Binding var item: Item?
    let onDismiss: (() -> Void)?
    let page: (Item) -> Page
    @State private var presenter = Presenter()
    @Environment(\.presentationLevel) private var level

    func body(content: Content) -> some View {
        let showing = presenter.shows(item, at: level)
        content.sheet(item: Binding(get: { showing }, set: { if $0 == nil, presenter.takesSystemClose(at: level) { item = nil } }), onDismiss: presenter.systemDismissal(onDismiss)) { shown in
            page(shown)
                .presentationPage(of: presenter, at: level, closesOnTouchesOutside: false, dismissed: onDismiss) {
                    if PresentationFront.leavingCloses(shown.id, asked: item?.id) { item = nil }
                }
        }
    }
}

private struct PopoverPresenting<Page: View>: ViewModifier {
    @Binding var isPresented: Bool
    let arrowEdge: Edge
    let page: () -> Page
    @State private var presenter = Presenter()
    @Environment(\.presentationLevel) private var level

    func body(content: Content) -> some View {
        let showing = presenter.shows(isPresented, at: level)
        content.popover(isPresented: Binding(get: { showing }, set: { if !$0, presenter.takesSystemClose(at: level) { isPresented = false } }), arrowEdge: arrowEdge) {
            page()
                .presentationPage(of: presenter, at: level, closesOnTouchesOutside: true, dismissed: nil) {
                    if PresentationFront.leavingCloses(true, asked: isPresented) { isPresented = false }
                }
        }
    }
}

private struct QuestionPresenting<Item>: ViewModifier {
    @Binding var item: Item?
    let list: (Item) -> ChoiceList
    @State private var presenter = Presenter()
    @Environment(\.presentationLevel) private var level

    func body(content: Content) -> some View {
        let asking = presenter.shows(item, at: level)
        content.question(Binding(get: { asking }, set: { item = $0 }), list)
    }
}

private extension View {
    func presentationPage(of presenter: Presenter, at level: ObjectIdentifier?, closesOnTouchesOutside: Bool, dismissed: (() -> Void)?, leaves: @escaping () -> Void) -> some View {
        #if os(iOS)
        return environment(\.presentationLevel, ObjectIdentifier(presenter))
            .environment(\.isInTab, false)
            .environment(\.formIntro, nil)
            .background {
                PresentationWatcher(presenter: presenter, level: level, closesOnTouchesOutside: closesOnTouchesOutside, dismissed: dismissed, leaves: leaves)
            }
        #else
        return environment(\.presentationLevel, ObjectIdentifier(presenter))
            .environment(\.isInTab, false)
            .environment(\.formIntro, nil)
        #endif
    }
}

#if os(iOS)
@Observable
final class PresentationPages {
    static let shared = PresentationPages()

    private(set) var changes = 0
    @ObservationIgnored fileprivate let watchers = NSHashTable<PageWatcher>.weakObjects()

    func touched(at point: CGPoint, in window: UIWindow) {
        for watcher in watchers.allObjects {
            watcher.touched(at: point, in: window)
        }
    }

    fileprivate func front(of presenter: Presenter, at level: ObjectIdentifier?) -> PresentationFront {
        _ = changes
        if let motion = presenter.page?.motion { return .ownPage(motion) }
        let another = watchers.allObjects.contains { $0.presenter !== presenter && $0.level == level && $0.motion != nil }
        return another ? .otherPage : .clear
    }

    fileprivate func changed() {
        Task { self.changes &+= 1 }
    }
}

private struct PresentationWatcher: UIViewControllerRepresentable {
    let presenter: Presenter
    let level: ObjectIdentifier?
    let closesOnTouchesOutside: Bool
    let dismissed: (() -> Void)?
    let leaves: () -> Void

    func makeUIViewController(context: Context) -> PageWatcher {
        PageWatcher()
    }

    func updateUIViewController(_ watcher: PageWatcher, context: Context) {
        watcher.presenter = presenter
        watcher.level = level
        watcher.closesOnTouchesOutside = closesOnTouchesOutside
        watcher.dismissed = dismissed
        watcher.leaves = leaves
        watcher.close = context.environment.dismiss
    }
}

private final class PageWatcher: UIViewController {
    weak var presenter: Presenter?
    var level: ObjectIdentifier?
    var closesOnTouchesOutside = false
    var dismissed: (() -> Void)?
    var leaves: () -> Void = {}
    var close: DismissAction?
    private weak var page: UIViewController?
    private var hasLeft = false
    private var isClosing = false

    var motion: PageMotion? {
        guard let page, page.presentingViewController != nil else { return nil }
        let transition = page.transitionCoordinator
        return PageMotion(isBeingPresented: page.isBeingPresented, isBeingDismissed: page.isBeingDismissed, isInteractive: transition?.isInteractive == true, isCancelled: transition?.isCancelled == true)
    }

    override func loadView() {
        view = UIView()
        view.isUserInteractionEnabled = false
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        hasLeft = false
        isClosing = false
        follow()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        follow()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        guard let page, page.isBeingDismissed else { return }
        if let transition = page.transitionCoordinator, transition.isInteractive {
            transition.notifyWhenInteractionChanges { [weak self] context in
                if context.isCancelled { PresentationPages.shared.changed() } else { self?.leave() }
            }
        } else {
            leave()
        }
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        guard let page, page.isBeingDismissed || page.presentingViewController == nil else { return }
        leave()
        PresentationPages.shared.watchers.remove(self)
        Task { self.gone() }
    }

    func touched(at point: CGPoint, in window: UIWindow) {
        guard closesOnTouchesOutside, !isClosing, motion == .arriving || motion == .settled, let page, page.view.window === window, page.presentedViewController == nil,
              page.modalPresentationStyle == .popover,
              page.presentingViewController?.traitCollection.horizontalSizeClass == .regular,
              window.hitTest(point, with: nil)?.isDescendant(of: page.view) != true else { return }
        isClosing = true
        close?()
    }

    private func follow() {
        var root: UIViewController = self
        while let parent = root.parent { root = parent }
        guard root.presentingViewController != nil else { return }
        page = root
        presenter?.page = self
        PresentationPages.shared.watchers.add(self)
        PresentationPages.shared.changed()
    }

    private func leave() {
        guard !hasLeft else { return }
        hasLeft = true
        leaves()
        PresentationPages.shared.changed()
    }

    private func gone() {
        dismissed?()
        PresentationPages.shared.changed()
    }
}
#endif
