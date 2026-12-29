import PotooUpdates
import Testing

struct UpdateOfferTests {
    @Test func onlyAReleaseWithItsOwnSignatureUpdatesItself() {
        #expect(UpdateOffer(hasFeed: true, team: nil) == .releases)
        #expect(UpdateOffer(hasFeed: true, team: "ABCDE12345") == .signedAgain)
        #expect(UpdateOffer(hasFeed: false, team: nil) == .none)
        #expect(UpdateOffer(hasFeed: false, team: "ABCDE12345") == .none)
    }
}
