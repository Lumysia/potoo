import Foundation
import PotooInterface
import PotooSigning

private struct EmptyVault: IdentityVault {
    func load() throws(Reason) -> KeptIdentity? { nil }
    func save(_ identity: KeptIdentity) throws(Reason) {}
    func remove() throws(Reason) {}
}

extension DeviceSigner {
    package static var plain: DeviceSigner {
        DeviceSigner(isRequired: false, app: AppSignature(executable: URL(fileURLWithPath: "/dev/null"), profile: nil), vault: EmptyVault())
    }
}
