import Foundation
import Observation
import PotooInterface

@Observable
public final class GameSigningModel {
    public private(set) var state = GameSigningState(isRequired: false)
    public var failure: Reason?
    private let signing: any GameSigning
    private let changed: () async -> Void

    public init(signing: any GameSigning, changed: @escaping () async -> Void = {}) {
        self.signing = signing
        self.changed = changed
    }

    public func reload() async {
        state = await signing.state()
    }

    public func importCertificate(from file: URL, password: String) async {
        failure = await attempt { try await self.signing.importCertificate(from: file, password: password) }
        await reload()
        await changed()
    }

    public func removeCertificate() async {
        failure = await attempt { try await self.signing.removeCertificate() }
        await reload()
        await changed()
    }
}
