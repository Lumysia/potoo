import Foundation
import PotooAppModel
import Testing

struct MessageLinksTests {
    @Test(arguments: [
        ("look https://example.com/a?b=1 now", "https://example.com/a?b=1"),
        ("(https://example.com/page).", "https://example.com/page"),
        ("see http://example.org, ok", "http://example.org"),
    ])
    func aWebLinkInTheTextIsFound(text: String, expected: String) {
        #expect(MessageLinks.link(in: text)?.absoluteString == expected)
    }

    @Test(arguments: ["no link here", "mailto:a@b.c", "ftp://example.com", "https://localhost", "example.com"])
    func otherTextHasNoLink(text: String) {
        #expect(MessageLinks.link(in: text) == nil)
    }

    @Test func aPreviewStandsInOnlyForALoneLink() {
        #expect(MessageLinks.isOnlyLink(" https://example.com/x \n"))
        #expect(!MessageLinks.isOnlyLink("watch https://example.com/x"))
        #expect(!MessageLinks.isOnlyLink("hello"))
    }
}
