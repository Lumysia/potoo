import PotooAppModel
import SwiftUI

extension EnvironmentValues {
    /// Whether the buttons here are the default of their sheet or page: Return presses them, and
    /// so does A on a game controller when nothing else there takes A.
    @Entry var isDefaultButton = false
    /// The group of buttons and rows a game controller moves through that the views here are in.
    @Entry var controllerFocus: ControllerFocusGroup?
    /// The item of that group the views here make up, for a button inside it to say what A does.
    @Entry var controllerFocusItem: AnyHashable?
}

extension View {
    /// Makes this button its sheet's or page's default: Return presses it, as on any default
    /// button, and an `AsyncButton` is pressed by A on a controller too.
    func defaultButton() -> some View {
        keyboardShortcut(.defaultAction)
            .environment(\.isDefaultButton, true)
    }

    /// Makes this plain button its sheet's or page's default, pressed by Return and by A on a
    /// controller, which runs `press`. A `disabled` applied after it turns both off.
    func defaultButton(_ press: @escaping () -> Void) -> some View {
        modifier(DefaultPress(press: press))
    }

    /// Makes the buttons and rows marked with `controllerFocus` inside this view a group a game
    /// controller moves through: the d-pad or the stick goes to the nearest one that way, A
    /// presses it, and the page scrolls to keep it in view. A keyboard keeps the platform's own
    /// focus and default buttons. Focus starts on the default item, else the first.
    func controllerFocusGroup() -> some View {
        modifier(FocusGroupOwner())
    }

    /// One stop of the controller focus group around it, ringed while focus is on it. A presses
    /// it by running `action`, or an `AsyncButton` inside it presses itself.
    func controllerFocus(_ id: some Hashable, isDefault: Bool = false, shape: FocusRingShape = .rounded(12), action: (() -> Void)? = nil) -> some View {
        modifier(FocusItem(id: AnyHashable(id), isDefault: isDefault, shape: shape, action: action))
    }
}

/// Where a game controller's focus is among a page's buttons and rows, found by where they sit
/// on screen, so the d-pad goes the way it points whatever the layout.
@MainActor @Observable final class ControllerFocusGroup {
    private(set) var focused: AnyHashable?

    private struct Item {
        var frame: CGRect = .zero
        var isShown = false
        var isDefault = false
        var isEnabled = true
    }

    @ObservationIgnored private var items: [AnyHashable: Item] = [:]
    @ObservationIgnored private var actions: [AnyHashable: () -> Void] = [:]
    @ObservationIgnored private var wasMoved = false

    func add(_ id: AnyHashable, isDefault: Bool, isEnabled: Bool) {
        items[id, default: Item()].isShown = true
        items[id]?.isDefault = isDefault
        items[id]?.isEnabled = isEnabled
        place()
    }

    func setAction(_ id: AnyHashable, _ action: @escaping () -> Void) {
        actions[id] = action
    }

    func setEnabled(_ id: AnyHashable, _ isEnabled: Bool) {
        items[id]?.isEnabled = isEnabled
        place()
    }

    func setFrame(_ id: AnyHashable, _ frame: CGRect) {
        items[id, default: Item()].frame = frame
        if !wasMoved { place() }
    }

    func remove(_ id: AnyHashable) {
        items[id] = nil
        place()
    }

    private var reachable: [AnyHashable: Item] {
        items.filter { $0.value.isShown && $0.value.isEnabled }
    }

    func handle(_ command: InputCommand) -> Bool {
        switch command {
        case .move(let direction):
            guard let focused, let from = items[focused]?.frame else { return false }
            guard let next = nearest(to: from, direction) else { return false }
            wasMoved = true
            self.focused = next
            return true
        case .activate:
            guard let focused, reachable[focused] != nil, let action = actions[focused] else { return false }
            action()
            return true
        default:
            return false
        }
    }

    /// Keeps focus on an item that can take it: the default one until the player moves, and
    /// otherwise the one first on screen.
    private func place() {
        let reachable = self.reachable
        if let focused, reachable[focused] != nil, wasMoved || reachable[focused]?.isDefault == true {
            return
        }
        let start = reachable.first { $0.value.isDefault }?.key
            ?? reachable.min { Self.reads(before: $0.value.frame, $1.value.frame) }?.key
        if focused != start { focused = start }
        if start == nil { wasMoved = false }
    }

    private static func reads(before a: CGRect, _ b: CGRect) -> Bool {
        abs(a.minY - b.minY) > 1 ? a.minY < b.minY : a.minX < b.minX
    }

    /// The item nearest `frame` in `direction`: the least way along it, with a sideways miss
    /// counting three times as much, so a row below is found before one far to the side.
    private func nearest(to frame: CGRect, _ direction: GridDirection) -> AnyHashable? {
        var best: (id: AnyHashable, score: CGFloat)?
        for (id, item) in reachable where id != focused {
            let other = item.frame
            let along: CGFloat
            let miss: CGFloat
            switch direction {
            case .down:
                along = other.midY - frame.midY
                miss = Self.gap(frame.minX, frame.maxX, other.minX, other.maxX)
            case .up:
                along = frame.midY - other.midY
                miss = Self.gap(frame.minX, frame.maxX, other.minX, other.maxX)
            case .right:
                along = other.midX - frame.midX
                miss = Self.gap(frame.minY, frame.maxY, other.minY, other.maxY)
            case .left:
                along = frame.midX - other.midX
                miss = Self.gap(frame.minY, frame.maxY, other.minY, other.maxY)
            }
            guard along > 1 else { continue }
            let score = along + 3 * miss
            if score < best?.score ?? .infinity { best = (id, score) }
        }
        return best?.id
    }

    private static func gap(_ lower: CGFloat, _ upper: CGFloat, _ otherLower: CGFloat, _ otherUpper: CGFloat) -> CGFloat {
        max(0, max(otherLower - upper, lower - otherUpper))
    }
}

private struct DefaultPress: ViewModifier {
    let press: () -> Void
    @Environment(\.isEnabled) private var isEnabled

    func body(content: Content) -> some View {
        content
            .keyboardShortcut(.defaultAction)
            .controllerCommands(isEnabled: isEnabled, isFallback: true) { command in
                guard command == .activate else { return false }
                press()
                return true
            }
    }
}

private struct FocusGroupOwner: ViewModifier {
    @State private var group = ControllerFocusGroup()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        ScrollViewReader { reader in
            content
                .environment(\.controllerFocus, group)
                .environment(\.showsInputFocus, ControllerInput.shared.isControllerInUse)
                .controllerCommands { group.handle($0) }
                .onChange(of: group.focused) { _, focused in
                    guard let focused, ControllerInput.shared.isControllerInUse else { return }
                    withAnimation(reduceMotion ? nil : .smooth) { reader.scrollTo(focused) }
                }
        }
    }
}

private struct FocusItem: ViewModifier {
    let id: AnyHashable
    let isDefault: Bool
    let shape: FocusRingShape
    let action: (() -> Void)?
    @Environment(\.controllerFocus) private var group
    @Environment(\.isEnabled) private var isEnabled

    func body(content: Content) -> some View {
        if let action { group?.setAction(id, action) }
        return Group {
            if let group {
                item(content, in: group)
            } else {
                content
            }
        }
    }

    private func item(_ content: Content, in group: ControllerFocusGroup) -> some View {
        content
            .environment(\.controllerFocusItem, id)
            .inputFocus(group.focused == id, .ring(shape))
            .id(id)
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { group.setFrame(id, $0) }
            .onAppear { group.add(id, isDefault: isDefault, isEnabled: isEnabled) }
            .onChange(of: isEnabled) { group.setEnabled(id, isEnabled) }
            .onDisappear { group.remove(id) }
    }
}
