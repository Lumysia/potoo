import PotooAppModel
import SwiftUI

extension EnvironmentValues {
    @Entry var isDefaultButton = false
    @Entry var controllerFocus: ControllerFocusGroup?
    @Entry var hasControllerFocus = false
    @Entry var controllerMenu: ChoiceList?
    @Entry var controllerRegions = ControllerRegions()
}

enum ControllerRegion: Hashable {
    case bar, pane, accessory
}

struct ControllerRegions {
    private var groups: [ControllerRegion: ControllerFocusGroup] = [:]
    private var memberships: Set<ControllerRegion> = []

    subscript(region: ControllerRegion) -> ControllerFocusGroup? {
        get { groups[region] }
        set { groups[region] = newValue }
    }

    func isIn(_ region: ControllerRegion) -> Bool {
        memberships.contains(region)
    }

    mutating func set(_ region: ControllerRegion, isIn: Bool) {
        if isIn { memberships.insert(region) } else { memberships.remove(region) }
    }

    @MainActor func quiets(layer: Int) -> Bool {
        layer == InputLayer.window && groups.contains { $0.value.isEnteredFromPage && !memberships.contains($0.key) }
    }

    @MainActor func leave() {
        for group in groups.values { group.leave() }
    }
}

extension View {
    func defaultButton() -> some View {
        keyboardShortcut(.defaultAction)
            .environment(\.isDefaultButton, true)
    }

    func defaultButton(_ press: @escaping () -> Void) -> some View {
        modifier(DefaultPress(press: press))
    }

    func controllerFocusGroup() -> some View {
        modifier(FocusGroupOwner())
    }

    func controllerFocus(isDefault: Bool = false, isInBar: Bool = false, shape: FocusRingShape = .rounded(12), answer: @escaping (InputCommand) -> Bool = { _ in false }) -> some View {
        modifier(FocusStop(isDefault: isDefault, isInBar: isInBar, shape: shape, answer: answer))
    }

    func controllerBar() -> some View {
        modifier(RegionOwner(region: .bar, entry: .up, isAlone: false))
    }

    func controllerPane(isAlone: Bool) -> some View {
        modifier(RegionOwner(region: .pane, entry: .right, isAlone: isAlone))
    }

    /// The bar above the tabs, entered with down from the last thing on any page.
    func controllerAccessory() -> some View {
        modifier(RegionOwner(region: .accessory, entry: .down, isAlone: false))
    }

    func inControllerAccessory() -> some View {
        transformEnvironment(\.controllerRegions) { $0.set(.accessory, isIn: true) }
            .environment(\.showsInputFocus, ControllerInput.shared.isControllerInUse)
    }

    func inControllerPane() -> some View {
        modifier(PaneContent())
    }

    func controllerFocus(isDefault: Bool = false, isInBar: Bool = false, shape: FocusRingShape = .rounded(12), action: @escaping () -> Void) -> some View {
        controllerFocus(isDefault: isDefault, isInBar: isInBar, shape: shape) { command in
            guard command == .activate else { return false }
            action()
            return true
        }
    }
}

@MainActor @Observable final class ControllerFocusGroup {
    private(set) var focused: UUID?

    @ObservationIgnored private var layout: FocusLayout<UUID>

    init(waitsToBeEntered: Bool = false) {
        self.waitsToBeEntered = waitsToBeEntered
        layout = FocusLayout(waitsToBeEntered: waitsToBeEntered)
    }

    private(set) var waitsToBeEntered: Bool

    var isEntered: Bool { focused != nil }

    var isEnteredFromPage: Bool { waitsToBeEntered && isEntered }

    func setWaitsToBeEntered(_ waits: Bool) {
        if waitsToBeEntered != waits { waitsToBeEntered = waits }
        change { $0.waitsToBeEntered = waits }
    }

    func add(_ id: UUID, isDefault: Bool, isInBar: Bool, isEnabled: Bool) {
        change { $0.add(id, isDefault: isDefault, isInBar: isInBar, isEnabled: isEnabled) }
    }

    func setEnabled(_ id: UUID, _ isEnabled: Bool) {
        change { $0.setEnabled(id, isEnabled) }
    }

    func setFrame(_ id: UUID, _ frame: CGRect) {
        change { $0.setFrame(id, frame) }
    }

    func remove(_ id: UUID) {
        change { $0.remove(id) }
    }

    func handle(_ command: InputCommand) -> Bool {
        guard case .move(let direction) = command else { return false }
        var moved = false
        change { moved = $0.move(direction) }
        return moved
    }

    func enter() -> Bool {
        var entered = false
        change { entered = $0.enter() }
        return entered
    }

    func leave() {
        change { $0.leave() }
    }

    private func change(_ update: (inout FocusLayout<UUID>) -> Void) {
        update(&layout)
        if focused != layout.focused { focused = layout.focused }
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
                .toggleStyle(ControllerToggleStyle())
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

private struct RegionOwner: ViewModifier {
    let region: ControllerRegion
    let entry: GridDirection
    let isAlone: Bool
    @State private var group = ControllerFocusGroup(waitsToBeEntered: true)

    func body(content: Content) -> some View {
        content
            .transformEnvironment(\.controllerRegions) { regions in
                regions[region] = group
                regions.set(region, isIn: false)
            }
            .controllerCommands(isFallback: true, isLast: region == .accessory, answer)
            .transformEnvironment(\.controllerRegions) { regions in
                regions[region] = group
                regions.set(region, isIn: true)
            }
            .onChange(of: isAlone, initial: true) { group.setWaitsToBeEntered(!isAlone) }
            .onDisappear { group.leave() }
    }

    private func answer(_ command: InputCommand) -> Bool {
        guard group.isEntered else { return command == .move(entry) && group.enter() }
        guard !isAlone else { return group.handle(command) }
        switch command {
        case .back:
            group.leave()
        case .move(entry.opposite):
            if !group.handle(command) { group.leave() }
        case .move:
            _ = group.handle(command)
        default:
            break
        }
        return true
    }
}

private struct PaneContent: ViewModifier {
    @Environment(\.controllerRegions) private var regions
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        ScrollViewReader { reader in
            content
                .transformEnvironment(\.controllerRegions) { $0.set(.pane, isIn: true) }
                .environment(\.showsInputFocus, ControllerInput.shared.isControllerInUse)
                .onChange(of: regions[.pane]?.focused) { _, focused in
                    guard let focused, ControllerInput.shared.isControllerInUse else { return }
                    withAnimation(reduceMotion ? nil : .smooth) { reader.scrollTo(focused) }
                }
        }
    }
}

private struct FocusStop: ViewModifier {
    let isDefault: Bool
    let isInBar: Bool
    let shape: FocusRingShape
    let answer: (InputCommand) -> Bool
    @State private var id = UUID()
    @Environment(\.controllerFocus) private var pageGroup
    @Environment(\.controllerRegions) private var regions
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.controllerMenu) private var menu
    @Environment(\.showChoices) private var showChoices

    func body(content: Content) -> some View {
        if let group {
            let isFocused = group.focused == id
            content
                .environment(\.hasControllerFocus, isFocused)
                .inputFocus(isFocused, .ring(shape))
                .id(id)
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { group.setFrame(id, $0) }
                .onAppear { group.add(id, isDefault: isDefault, isInBar: isInBar, isEnabled: isReachable) }
                .onChange(of: isReachable) { group.setEnabled(id, isReachable) }
                .onDisappear { group.remove(id) }
                .controllerCommands(isEnabled: isFocused && isReachable) { command in
                    if isEnabled, answer(command) { return true }
                    guard command == .menu, let menu else { return false }
                    showChoices(menu)
                    return true
                }
                .transformEnvironment(\.controllerRegions) { if isInSectionBar { $0.set(.bar, isIn: true) } }
                .transformEnvironment(\.showsInputFocus) { if isInSectionBar { $0 = ControllerInput.shared.isControllerInUse } }
        } else {
            content
        }
    }

    private var group: ControllerFocusGroup? {
        pageGroup ?? (isInBar ? regions[.bar] : nil) ?? (regions.isIn(.pane) ? regions[.pane] : nil) ?? (regions.isIn(.accessory) ? regions[.accessory] : nil)
    }

    private var isInSectionBar: Bool { pageGroup == nil && isInBar && regions[.bar] != nil }

    private var isReachable: Bool { isEnabled || menu != nil }
}

private struct ControllerToggleStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        let isOn = configuration.$isOn
        Toggle(configuration)
            .controllerFocus { isOn.wrappedValue.toggle() }
    }
}
