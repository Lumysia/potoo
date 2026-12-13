/// Why something can't be done or failed: the one error type every Potoo protocol throws.
///
/// A reason is data, not text: a stable `code` the interface turns into words, and `details`
/// it may show (a step name, a size). Every entry point that asks the same question gets the
/// same reason from the same place, so the library, an invite card and a notification agree.
public struct Reason: Error, Hashable, Codable, Sendable, CustomStringConvertible {
    public var code: String
    public var details: [String: String]

    public init(_ code: String, _ details: [String: String] = [:]) {
        self.code = code
        self.details = details
    }

    /// Wraps any error: a `Reason` stays itself, cancellation becomes `.cancelled`.
    public init(_ error: any Error) {
        switch error {
        case let reason as Reason: self = reason
        case is CancellationError: self = .cancelled
        default: self.init("unexpected", ["error": String(describing: error)])
        }
    }

    public var description: String {
        details.isEmpty ? code : "\(code) \(details.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: " "))"
    }
}

extension Reason {
    public static let cancelled = Reason("cancelled")
    public static let notFound = Reason("not-found")
    /// Data from a newer app version: an unknown kind or a format version above ours.
    public static let needsNewerApp = Reason("needs-newer-app")
    public static let offline = Reason("offline")
    public static let notEnoughSpace = Reason("not-enough-space")
    public static let unsupported = Reason("unsupported")
    public static let busy = Reason("busy")
    public static let malformed = Reason("malformed")
}

/// Whether an action is offered, and if not, why.
public enum Availability: Hashable, Sendable {
    case available
    case unavailable(Reason)

    public var isAvailable: Bool {
        if case .available = self { true } else { false }
    }
}
