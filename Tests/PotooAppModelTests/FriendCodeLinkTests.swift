import BurrowCore
import BurrowFake
import Foundation
import PotooAppModel
import PotooFakes
import PotooInterface
import PotooTestWorld
import Testing

@Suite(.timeLimit(.minutes(1)))
struct FriendCodeLinkTests {
    let code = FriendCode("7QXM4KD2HN9RWC3T")!

    @Test func aFriendCodesLinksSpellItOutInGroups() {
        #expect(AppRoute.addFriend(code).url.absoluteString == "potoo://add-friend/7QXM-4KD2-HN9R-WC3T")
        #expect(AppRoute.addBuildHost(code).url.absoluteString == "potoo://add-build-host/7QXM-4KD2-HN9R-WC3T")
    }

    @Test(arguments: [
        "7QXM-4KD2-HN9R-WC3T",
        "7qxm4kd2hn9rwc3t",
        " 7QXM 4KD2 HN9R WC3T\n",
        "potoo://add-friend/7QXM-4KD2-HN9R-WC3T",
        "potoo://add-friend/7qxm4kd2hn9rwc3t",
        "\npotoo://add-build-host/7QXM-4KD2-HN9R-WC3T ",
    ])
    func whatIsScannedOrPastedGivesTheCodeFromABareCodeOrEitherLink(_ text: String) {
        #expect(FriendCode(shared: text) == code)
    }

    @Test(arguments: [
        "",
        "7QXM-4KD2-HN9R-WC3",
        "potoo://add-friend",
        "potoo://add-friend/7QXM",
        "potoo:add-friend/7QXM-4KD2-HN9R-WC3T",
        "potoo://game/0100f00d00010000",
        "https://example.com/add-friend/7QXM-4KD2-HN9R-WC3T",
        "burrow:invite/7QXM4KD2HN9RWC3T",
    ])
    func textWithoutAFriendCodeIsRefused(_ text: String) {
        #expect(FriendCode(shared: text) == nil)
    }

    @Test(arguments: ["potoo://add-friend/7QXM", "potoo://add-build-host/not-a-code", "potoo://add-friend/7QXM-4KD2-HN9R-WC3T/more"])
    func aLinkWithABrokenCodeNamesNothing(_ link: String) throws {
        let url = try #require(URL(string: link))
        #expect(throws: Reason.malformed) { try AppRoute(url: url) }
    }

    @Test func aFriendLinkOpensAddFriendWithItsCode() async throws {
        let app = AppModel(services: try await TestWorld.services(.preview, deviceClass: .iPhone))
        app.open(AppRoute.addFriend(code).url)
        #expect(app.section == .friends)
        #expect(app.presented == .addFriend(code))
    }

    @Test func aBuildHostLinkOpensAddBuildHostWithItsCode() async throws {
        let app = AppModel(services: try await TestWorld.services(.preview, deviceClass: .iPad))
        app.open(AppRoute.addBuildHost(code).url)
        #expect(app.section == .library)
        #expect(app.presented == .addBuildHost(code))
    }

    @Test func aFriendLinkWaitsForAnOnlineIdentityAndThenOpens() async throws {
        let app = AppModel(services: try await TestWorld.services(.empty, deviceClass: .iPhone))
        app.open(AppRoute.addFriend(code).url)
        #expect(app.identity.step == .choose)
        await app.identity.create(name: "Robin", deviceName: "Test Phone")
        await app.identity.confirmRecoveryPhraseSaved()
        #expect(app.presented == .addFriend(code))
    }

    @Test func aPastedLinkFindsThePersonLikeTheirCode() async throws {
        let fake = FakeBurrow(.fresh("Player"))
        let app = AppModel(services: TestWorld.services(on: try await FakeScenario.preview(deviceClass: .mac).device, burrow: .ready(fake.burrow)))
        let ines = fake.requestFriendship(from: Profile(name: "Ines"))
        try await fake.burrow.friends.accept(ines)
        try await fake.burrow.friends.remove(ines)
        let link = AppRoute.addFriend(FakeBurrow.friendCode(of: ines)).url.absoluteString

        let friends = app.friends(on: fake.burrow)
        #expect(await friends.codeFinder().found(by: link)?.person == ines)
        #expect(friends.failure == nil)
        #expect(await app.buildHosts(on: fake.burrow).codeFinder().found(by: link)?.introduction.person == ines)
    }
}
