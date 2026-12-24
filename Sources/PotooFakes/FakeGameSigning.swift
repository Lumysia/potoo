import Foundation
import PotooInterface

public actor FakeGameSigning: GameSigning {
    public private(set) var current: GameSigningState
    private let password: String
    private let offered: SigningCertificate

    public init(_ state: GameSigningState = GameSigningState(isRequired: true), password: String = "potoo", offering certificate: SigningCertificate = SigningCertificate(name: "Example Development: Robin", team: "TEAM123456", expires: Date(timeIntervalSinceNow: 300 * 86_400))) {
        current = state
        self.password = password
        offered = certificate
    }

    public func state() async -> GameSigningState { current }

    public func importCertificate(from file: URL, password: String) async throws(Reason) {
        guard password == self.password else { throw .signingPasswordWrong }
        current.certificate = offered
        current.problem = nil
    }

    public func removeCertificate() async throws(Reason) {
        current.certificate = nil
        current.problem = nil
    }
}
