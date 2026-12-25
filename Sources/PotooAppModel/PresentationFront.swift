public enum PageMotion: Equatable, Sendable, CaseIterable {
    case arriving
    case settled
    case dragged
    case returning
    case leaving

    public init(isBeingPresented: Bool, isBeingDismissed: Bool, isInteractive: Bool, isCancelled: Bool) {
        if isBeingDismissed {
            self = isInteractive ? .dragged : isCancelled ? .returning : .leaving
        } else {
            self = isBeingPresented ? .arriving : .settled
        }
    }
}

public enum PresentationFront: Equatable, Sendable {
    case clear
    case otherPage
    case ownPage(PageMotion)

    public func shows<Item>(_ wanted: Item?) -> Item? {
        waits ? nil : wanted
    }

    public func shows(_ wanted: Bool) -> Bool {
        !waits && wanted
    }

    public var takesSystemClose: Bool {
        if case .ownPage(let motion) = self { motion != .leaving } else { false }
    }

    public static func leavingCloses<ID: Equatable>(_ page: ID, asked wanted: ID?) -> Bool {
        wanted == page
    }

    private var waits: Bool {
        switch self {
        case .clear: false
        case .otherPage: true
        case .ownPage(let motion): motion == .leaving
        }
    }
}
