import Foundation
@testable import PotooConsole
import PotooInterface
import Testing

struct SwitchShopsTests {
    private static let title: TitleID = "0400000000012000"
    private static let jpeg = Data([0xFF, 0xD8, 0xFF, 0xE0, 1, 2])
    private static let link = URL(string: "https://ec.nintendo.com/apps/0400000000012000/US")!
    private static let icon = URL(string: "https://api.nlib.cc/nx/0400000000012000/icon")!
    private static let square = URL(string: "https://assets.nintendo.com/image/upload/c_fill,w_1024,h_1024/q_auto/f_jpg/store/quiz-square")!
    private static let page = Data("""
    <html><script id="__NEXT_DATA__" type="application/json">{"props":{"pageProps":{"initialApolloState":{
    "Product:1":{"applicationId":null,"productImage":{"url":"https://assets.nintendo.com/image/upload/q_auto/f_auto/store/other"}},
    "Product:2":{"applicationId":"0400000000012000","productImage":{"url":"https://assets.nintendo.com/image/upload/q_auto/f_auto/store/quiz-wide"},
    "productImage({\\"shape\\":\\"square\\"})":{"url":"https://assets.nintendo.com/image/upload/q_auto/f_auto/store/quiz-square"}}}}}}</script></html>
    """.utf8)

    private func find(_ answers: [URL: (Data, Int)]) async throws(Reason) -> Data? {
        try await SwitchShops.find(.cover, of: Self.title) { url throws(Reason) in
            guard let answer = answers[url] else { throw .offline }
            return answer
        }
    }

    @Test func theStorePageNamesTheImagesOfTheTitleItWasAskedFor() throws {
        #expect(try NintendoStore.imageURL(.cover, of: Self.title, inPage: Self.page) == Self.square)
        #expect(try NintendoStore.imageURL(.banner, of: Self.title, inPage: Self.page)?.absoluteString == "https://assets.nintendo.com/image/upload/c_fill,w_1920,h_1080/q_auto/f_jpg/store/quiz-wide")
        #expect(try NintendoStore.imageURL(.cover, of: "0100000000010000", inPage: Self.page) == nil)
        #expect(throws: Reason.unexpected) { try NintendoStore.imageURL(.cover, of: Self.title, inPage: Data("<html></html>".utf8)) }
    }

    @Test func oneShopIsEnoughWhenTheOtherDoesNotAnswer() async throws {
        #expect(try await find([Self.link: (Self.page, 200), Self.square: (Self.jpeg, 200)]) == Self.jpeg)
        #expect(try await find([Self.icon: (Self.jpeg, 200)]) == Self.jpeg)
    }

    @Test func thereIsNoneOnlyWhenEveryShopSaysSo() async throws {
        #expect(try await find([Self.link: (Data(), 404), Self.icon: (Data(), 404)]) == nil)
        await #expect(throws: Reason.offline) { try await find([Self.link: (Data(), 404)]) }
        await #expect(throws: Reason.unexpected) { try await find([Self.link: (Data(), 404), Self.icon: (Data("<html>".utf8), 200)]) }
    }

    @Test func aTitleIsAskedForByItsUppercaseId() {
        #expect(TitleArchive.url(.banner, of: "01006f8002326000").absoluteString == "https://api.nlib.cc/nx/01006F8002326000/banner")
        #expect(NintendoStore.page(of: "01006f8002326000").absoluteString == "https://ec.nintendo.com/apps/01006F8002326000/US")
    }
}
