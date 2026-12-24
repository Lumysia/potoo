import Foundation
import PotooInterface

public actor FakeGameSigning: GameSigning {
    public private(set) var current: GameSigningState
    private let password: String
    private let offered: SigningCertificate

    public static let sample = SigningCertificate(name: "Example Development: Robin", team: "TEAM123456", expires: Date(timeIntervalSinceNow: 300 * 86_400))

    public init(_ state: GameSigningState = GameSigningState(isRequired: true, app: sample), password: String = "potoo", offering certificate: SigningCertificate = sample) {
        current = state
        self.password = password
        offered = certificate
    }

    public func state() async -> GameSigningState { current }

    public func importCertificate(_ file: Data, password: String) async throws(Reason) {
        guard password == self.password else { throw .signingPasswordWrong }
        current.certificate = offered
        current.problem = nil
    }

    public func removeCertificate() async throws(Reason) {
        current.certificate = nil
        current.problem = nil
    }
}
