import Foundation
@testable import PotooUpdates
import Testing

struct UpdateOfferTests {
    static let feed = "https://example.com/appcast.xml"

    @Test func aReleaseUpdatesItselfUntilSomebodySignsItAgain() {
        #expect(UpdateOffer(feed: Self.feed, key: UpdateOffer.releaseKey, team: nil) == .feed)
        #expect(UpdateOffer(feed: Self.feed, key: UpdateOffer.releaseKey, team: "ABCDE12345") == .signedAgain)
    }

    @Test func aCopyWithAKeyOfItsOwnTakesTheUpdatesOfThatKey() {
        #expect(UpdateOffer(feed: Self.feed, key: "their own", team: "ABCDE12345") == .feed)
    }

    @Test func aCopyWithoutAFeedHasNoUpdates() {
        #expect(UpdateOffer(feed: nil, key: nil, team: nil) == .none)
        #expect(UpdateOffer(feed: nil, key: nil, team: "ABCDE12345") == .none)
    }

    @Test func theReleaseWorkflowPutsTheSameKeyIn() throws {
        let file = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../.github/release/updates.plist")
        let plist = try PropertyListSerialization.propertyList(from: Data(contentsOf: file), format: nil) as? [String: Any]
        #expect(plist?["SUPublicEDKey"] as? String == UpdateOffer.releaseKey)
    }
}
