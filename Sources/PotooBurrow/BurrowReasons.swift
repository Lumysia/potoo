import BurrowCore
import PotooInterface

extension Reason {
    public init(burrow error: BurrowError) {
        switch error {
        case .notFound: self = .notFound
        case .unreachable, .closed: self = .offline
        case .storageFull: self = .notEnoughSpace
        case .tooLarge: self = .tooLarge
        case .invalid: self = .malformed
        case .peerNeedsUpdate, .appNeedsUpdate: self = .needsNewerApp
        default: self = Reason.unexpected.with(["burrow": String(describing: error)])
        }
    }
}
