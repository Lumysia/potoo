import Foundation

/// The certificate a device signs its games with.
public struct SigningCertificate: Hashable, Sendable {
    /// The name of who it was issued to.
    public var name: String
    public var team: String
    public var expires: Date

    public init(name: String, team: String, expires: Date) {
        self.name = name
        self.team = team
        self.expires = expires
    }
}

public struct GameSigningState: Hashable, Sendable {
    /// Whether games run on this device only once they are signed with a certificate.
    public var isRequired: Bool
    /// The certificate this copy of the app was signed with, nil when it isn't signed by a developer.
    public var app: SigningCertificate?
    public var certificate: SigningCertificate?
    /// Why the certificate can't sign games now, nil when it can or there is none.
    public var problem: Reason?
    /// The memory the system gives this copy of the app beyond the usual, as its signature says.
    public var memory: Set<MemoryAllowance>

    public init(isRequired: Bool, app: SigningCertificate? = nil, certificate: SigningCertificate? = nil, problem: Reason? = nil, memory: Set<MemoryAllowance> = Set(MemoryAllowance.allCases)) {
        self.isRequired = isRequired
        self.app = app
        self.certificate = certificate
        self.problem = problem
        self.memory = memory
    }
}

/// What a signature can allow an app on iPhone and iPad beyond the usual memory. Big games need it.
public enum MemoryAllowance: String, CaseIterable, Hashable, Sendable {
    case increasedLimit = "com.apple.developer.kernel.increased-memory-limit"
    case extendedAddressing = "com.apple.developer.kernel.extended-virtual-addressing"
}

/// The identity this device signs downloaded games with: the certificate the app itself was
/// installed with, and its private key. It is kept in this device's Keychain and never leaves it.
public protocol GameSigning: Sendable {
    func state() async -> GameSigningState
    /// Reads a certificate with its private key (what a `.p12` file holds). One that can't sign for
    /// this app is refused, and the one before it stays.
    func importCertificate(_ file: Data, password: String) async throws(Reason)
    func removeCertificate() async throws(Reason)
}

/// Signs code that came to this device, so the system runs it.
public protocol BundleSigner: Sendable {
    func prepare(bundle: URL) throws(Reason)
    /// Why this device can't run the bundle's code, nil when it can.
    func blocker(ofBundle bundle: URL) -> Reason?
}
