import Foundation
import PotooFakes
import PotooInterface
import PotooTestSupport
import PotooTestWorld
import Testing
@testable import PotooAppModel

@MainActor
struct GameSigningModelTests {
    private let temporary = TemporaryFolder("signing")

    private func file(in folder: String = "files") throws -> URL {
        let folder = temporary.url.appendingPathComponent(folder)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appendingPathComponent("made-up.p12")
        try Data("made up".utf8).write(to: file)
        return file
    }

    @Test
    func aFileAsksForItsPasswordUntilTheRightOne() async throws {
        var changes = 0
        let model = GameSigningModel(signing: FakeGameSigning(password: "right")) { changes += 1 }
        let file = try file()
        await model.receive(file)
        #expect(model.failure == nil)
        #expect(model.locked?.name == "made-up.p12")
        #expect(model.locked?.refusedPassword == false)

        await model.unlock(password: "wrong")
        #expect(model.failure == nil)
        #expect(model.locked?.refusedPassword == true)
        #expect(model.state.certificate == nil)
        #expect(changes == 0)

        await model.unlock(password: "right")
        #expect(model.locked == nil)
        #expect(model.state.certificate?.team == "TEAM123456")
        #expect(FileManager.default.fileExists(atPath: file.path))

        await model.removeCertificate()
        #expect(model.state.certificate == nil)
        #expect(changes == 2)
    }

    @Test
    func aFileWithoutAPasswordNeedsNoQuestionAndStaysWhereItIs() async throws {
        let model = GameSigningModel(signing: FakeGameSigning(password: ""))
        let file = try file(in: "Inbox")
        await model.receive(file)
        #expect(model.locked == nil)
        #expect(model.state.certificate != nil)
        #expect(FileManager.default.fileExists(atPath: file.path))
    }

    @Test(arguments: CertificateLink.Installer.allCases)
    func anInstallersAnswerIsReadBack(installer: CertificateLink.Installer) throws {
        let certificate = Data((0...255).map(UInt8.init))
        let template = try #require(URLComponents(url: installer.request, resolvingAgainstBaseURL: false)?.queryItems?.first?.value)
        #expect(template == "potoo://certificate?cert=$(BASE64_CERT)&password=$(PASSWORD)")
        let text = certificate.base64EncodedString()
        let once = try #require(text.addingPercentEncoding(withAllowedCharacters: .alphanumerics))
        let twice = try #require(once.addingPercentEncoding(withAllowedCharacters: .alphanumerics))
        for written in [text, once, twice] {
            let answer = template.replacingOccurrences(of: "$(BASE64_CERT)", with: written).replacingOccurrences(of: "$(PASSWORD)", with: "A-1")
            let link = try #require(URL(string: answer))
            #expect(CertificateLink.isCertificate(link))
            let content = try #require(CertificateLink.content(of: link))
            #expect(content.file == certificate)
            #expect(content.password == "A-1")
        }
    }

    @Test
    func aLinkWithACertificateOpensThePageAndImportsIt() async throws {
        let app = AppModel(services: try await TestWorld.services(.empty, deviceClass: .iPhone))
        app.open(try #require(URL(string: "potoo://certificate?cert=TUlJ&password=potoo")))
        #expect(app.presented == .gameSigning)
        for _ in 0..<200 where app.gameSigning?.state.certificate == nil { try await Task.sleep(for: .milliseconds(10)) }
        #expect(app.gameSigning?.state.certificate == FakeGameSigning.sample)
    }

    @Test
    func aLinkWithoutACertificateSaysSo() async throws {
        let model = GameSigningModel(signing: FakeGameSigning())
        await model.receive(try #require(URL(string: "potoo://certificate?password=potoo")))
        #expect(model.failure == .signingCertificateUnreadable)
    }
}
