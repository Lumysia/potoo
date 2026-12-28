import Foundation
import PotooInterface

private struct EmptyVault: IdentityVault {
    func load() throws(Reason) -> KeptIdentity? { nil }
    func save(_ identity: KeptIdentity) throws(Reason) {}
    func remove() throws(Reason) {}
}

extension DeviceSigner {
    /// For a process that places no games: it has no certificate and never asks the keychain for one.
    package static var none: DeviceSigner {
        DeviceSigner(isRequired: false, app: AppSignature(executable: URL(fileURLWithPath: "/dev/null"), profile: nil), vault: EmptyVault())
    }
}
