import SwiftUI

extension View {
    /// Follows a sideways swipe across this view, with a finger or two on a trackpad: `moved`
    /// with how far it has gone (positive towards the start of the row) while it lasts, `ended`
    /// with that and where its speed would carry it once it lets go. An upward or downward swipe
    /// stays the page's. On a Mac a mouse's sideways wheel steps one item at a time (`stepped`).
    func bannerSwipes(moved: @escaping (CGFloat) -> Void, ended: @escaping (CGFloat, CGFloat) -> Void, stepped: @escaping (Int) -> Void) -> some View {
        #if os(iOS)
        gesture(SwipeRecognizer(moved: moved, ended: ended))
        #else
        modifier(TrackpadSwipes(moved: moved, ended: ended, stepped: stepped))
        #endif
    }
}

/// How far ahead of a release a swipe's speed is projected, in seconds.
private let carry: CGFloat = 0.2

#if os(iOS)
/// A pan that only starts sideways, ahead of the page's own scrolling, which waits to see whether
/// it does. It takes a trackpad's two-finger swipes on an iPad as well as touches.
private struct SwipeRecognizer: UIGestureRecognizerRepresentable {
    let moved: (CGFloat) -> Void
    let ended: (CGFloat, CGFloat) -> Void

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator {
        Coordinator()
    }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let pan = UIPanGestureRecognizer()
        pan.allowedScrollTypesMask = .continuous
        pan.delegate = context.coordinator
        return pan
    }

    func handleUIGestureRecognizerAction(_ pan: UIPanGestureRecognizer, context: Context) {
        let translation = pan.translation(in: nil).x
        switch pan.state {
        case .began, .changed:
            moved(translation)
        case .ended:
            ended(translation, translation + pan.velocity(in: nil).x * carry)
        case .cancelled, .failed:
            ended(translation, translation)
        default:
            break
        }
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
            guard let pan = recognizer as? UIPanGestureRecognizer else { return true }
            let velocity = pan.velocity(in: nil)
            return abs(velocity.x) > abs(velocity.y)
        }

        func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
            other.view is UIScrollView
        }
    }
}
#else
/// Two-finger swipes on a trackpad over the view, read from the window's scroll events: a
/// sideways one moves the row and is kept from the page, with the momentum after it; any other
/// goes on to the page as usual.
private struct TrackpadSwipes: ViewModifier {
    let moved: (CGFloat) -> Void
    let ended: (CGFloat, CGFloat) -> Void
    let stepped: (Int) -> Void
    @State private var isOver = false

    func body(content: Content) -> some View {
        content
            .onContinuousHover { phase in
                if case .active = phase { isOver = true } else { isOver = false }
            }
            .onDisappear { isOver = false }
            .background(ScrollWheel(isOver: isOver, moved: moved, ended: ended, stepped: stepped))
    }
}

/// Keeps the reader of the window's scroll events for as long as the row is in the window, with
/// the row's latest actions.
private struct ScrollWheel: NSViewRepresentable {
    let isOver: Bool
    let moved: (CGFloat) -> Void
    let ended: (CGFloat, CGFloat) -> Void
    let stepped: (Int) -> Void

    func makeCoordinator() -> ScrollWheelReader { ScrollWheelReader() }

    func makeNSView(context: Context) -> NSView {
        context.coordinator.start()
        return NSView()
    }

    func updateNSView(_ view: NSView, context: Context) {
        context.coordinator.isOver = isOver
        context.coordinator.moved = moved
        context.coordinator.ended = ended
        context.coordinator.stepped = stepped
    }

    static func dismantleNSView(_ view: NSView, coordinator: ScrollWheelReader) {
        coordinator.stop()
    }
}

private final class ScrollWheelReader {
    var isOver = false
    var moved: (CGFloat) -> Void = { _ in }
    var ended: (CGFloat, CGFloat) -> Void = { _, _ in }
    var stepped: (Int) -> Void = { _ in }
    private var monitor: Any?
    private var isSideways: Bool?
    private var translation: CGFloat = 0
    private var speed: CGFloat = 0
    private var lastEvent: TimeInterval = 0
    private var lastStep: TimeInterval = 0

    private static let stepInterval: TimeInterval = 0.2

    func start() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
            let scroll = WheelScroll(event)
            let taken = MainActor.assumeIsolated { self?.takes(scroll) ?? false }
            return taken ? nil : event
        }
    }

    func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        isSideways = nil
    }

    /// Whether the event moved the row, so the page doesn't scroll with it.
    private func takes(_ scroll: WheelScroll) -> Bool {
        if !scroll.momentum.isEmpty {
            defer {
                if scroll.momentum.contains(.ended) || scroll.momentum.contains(.cancelled) { isSideways = nil }
            }
            return isSideways == true
        }
        guard scroll.isPrecise, !scroll.phase.isEmpty else { return wheel(scroll) }
        if scroll.phase.contains(.began) || scroll.phase.contains(.mayBegin) {
            isSideways = nil
            translation = 0
            speed = 0
            lastEvent = scroll.time
        }
        if scroll.phase.contains(.changed) {
            if isSideways == nil, scroll.x != 0 || scroll.y != 0 {
                isSideways = isOver && abs(scroll.x) > abs(scroll.y)
            }
            guard isSideways == true else { return false }
            translation += scroll.x
            let interval = scroll.time - lastEvent
            if interval > 0 { speed = 0.6 * scroll.x / interval + 0.4 * speed }
            lastEvent = scroll.time
            moved(translation)
            return true
        }
        if scroll.phase.contains(.ended) || scroll.phase.contains(.cancelled) {
            guard isSideways == true else {
                isSideways = nil
                return false
            }
            ended(translation, translation + speed * carry)
            return true
        }
        return isSideways == true
    }

    /// A mouse's sideways wheel, a notch at a time, over the row.
    private func wheel(_ scroll: WheelScroll) -> Bool {
        guard isOver, abs(scroll.x) > abs(scroll.y) else { return false }
        if scroll.time - lastStep > Self.stepInterval {
            lastStep = scroll.time
            stepped(scroll.x > 0 ? -1 : 1)
        }
        return true
    }
}

/// What the row needs of a scroll event, read where the event arrives.
private nonisolated struct WheelScroll: Sendable {
    let x: CGFloat
    let y: CGFloat
    let isPrecise: Bool
    let phase: NSEvent.Phase
    let momentum: NSEvent.Phase
    let time: TimeInterval

    init(_ event: NSEvent) {
        x = event.scrollingDeltaX
        y = event.scrollingDeltaY
        isPrecise = event.hasPreciseScrollingDeltas
        phase = event.phase
        momentum = event.momentumPhase
        time = event.timestamp
    }
}
#endif
