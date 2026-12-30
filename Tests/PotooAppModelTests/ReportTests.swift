import BurrowCore
import BurrowFake
import Foundation
import PotooAppModel
import PotooBurrow
import PotooInterface
import PotooTestSupport
import PotooTestWorld
import Testing

@Suite(.timeLimit(.minutes(1)))
struct ReportTests {
    private func app(address: String? = "reports@example.org") async throws -> (AppModel, Burrow) {
        var services = try await TestWorld.services(.preview, deviceClass: .iPhone)
        services.reportAddress = address
        let app = AppModel(services: services)
        return (app, try #require(app.identity.burrow))
    }

    private func item(_ name: String, on burrow: Burrow) throws -> ReportedItem {
        let friend = try #require(burrow.friends.directory.friends.first { $0.profile.name == name })
        return ReportedItem(person: PersonRef(friend.id), name: name)
    }

    @Test func theMailArrivesWithEveryCharacterOfTheReport() throws {
        let mail = ReportMail(to: "reports+potoo@example.org", subject: "Report: 1 & 2", lines: ["a+b=c? 100% #1", "", "“你好” 🎮"])
        let url = try #require(mail.url)
        let parts = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false))
        #expect(parts.scheme == "mailto" && parts.path == "reports+potoo@example.org")
        #expect(!url.absoluteString.dropFirst("mailto:reports".count).contains("+"))
        #expect(parts.queryItems == [
            URLQueryItem(name: "subject", value: "Report: 1 & 2"),
            URLQueryItem(name: "body", value: "a+b=c? 100% #1\r\n\r\n“你好” 🎮"),
        ])
    }

    @Test func aVeryLongMessageIsCutSoTheMailStillOpens() {
        let mail = ReportMail(to: "reports@example.org", subject: "", lines: [String(repeating: "a", count: 9000), "end"])
        #expect(mail.body.count < 2100 && mail.body.hasSuffix("…\nend"))
    }

    @Test func aReportBlocksThePersonOnlyWhenAsked() async throws {
        let (app, burrow) = try await app()
        let friends = app.friends(on: burrow)
        let report = try #require(app.report(on: try item("Mira", on: burrow)))
        #expect(app.canReport && report.canBlock)
        #expect(await report.blockIfAsked())
        #expect(friends.blocked.isEmpty)
        report.alsoBlocks = true
        #expect(await report.blockIfAsked())
        #expect(friends.blocked.map(\.displayName) == ["Mira"])
        #expect(!report.canBlock)
    }

    @Test func onlyWhatSomeoneElseSentCanBeReported() throws {
        let fake = FakeBurrow()
        let friend = try #require(fake.burrow.friends.directory.friends.first).id
        let message = fake.receive(.text("Hi"), from: friend)
        #expect(ReportedItem(message, name: "A", me: fake.me)?.text == "Hi")
        #expect(ReportedItem(message, name: "A", me: friend) == nil)
        var withdrawn = message
        withdrawn.content = .retracted
        #expect(ReportedItem(withdrawn, name: "A", me: fake.me) == nil)
    }

    @Test func aCopyWithoutAnAddressOffersNoReport() async throws {
        let (app, burrow) = try await app(address: nil)
        #expect(!app.canReport)
        #expect(app.report(on: try item("Mira", on: burrow)) == nil)
    }
}
