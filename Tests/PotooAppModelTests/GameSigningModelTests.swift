import Foundation
import PotooFakes
import PotooInterface
import Testing
@testable import PotooAppModel

@MainActor
struct GameSigningModelTests {
    @Test
    func aWrongPasswordKeepsWhatWasThereAndTheRightOneShowsTheCertificate() async {
        var changes = 0
        let model = GameSigningModel(signing: FakeGameSigning(password: "right")) { changes += 1 }
        await model.importCertificate(from: URL(fileURLWithPath: "/made-up.p12"), password: "wrong")
        #expect(model.failure == .signingPasswordWrong)
        #expect(model.state == GameSigningState(isRequired: true))

        await model.importCertificate(from: URL(fileURLWithPath: "/made-up.p12"), password: "right")
        #expect(model.failure == nil)
        #expect(model.state.certificate?.team == "TEAM123456")

        await model.removeCertificate()
        #expect(model.state.certificate == nil)
        #expect(changes == 3)
    }
}
