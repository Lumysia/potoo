import BurrowCore
import PotooInterface

extension BurrowError {
    /// What failed in the words of Burrow or the servers it asked; nil for an answer that is no failure.
    public var raw: String? {
        switch self {
        case .notFound: nil
        case .finderUnreachable(let error): error
        default: "Burrow: \(self)"
        }
    }
}

extension Reason {
    public init(burrow error: BurrowError) {
        switch error {
        case .notFound: self = .notFound
        case .unreachable, .closed: self = .offline
        case .finderUnreachable(let error): self = .offline.with(["error": error])
        case .storageFull: self = .notEnoughSpace
        case .tooLarge: self = .tooLarge
        case .invalid: self = .malformed
        case .peerNeedsUpdate, .appNeedsUpdate: self = .needsNewerApp
        default: self = Reason.unexpected.with(["burrow": String(describing: error)])
        }
    }
}
