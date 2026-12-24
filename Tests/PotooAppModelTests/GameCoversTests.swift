import Foundation
import PotooAppModel
import PotooFakes
import PotooInterface
import PotooTestWorld
import Synchronization
import Testing

@Suite(.timeLimit(.minutes(1)))
struct GameCoversTests {
    @Test func aGameNotOnThisDeviceGetsItsShopBannerOnceAndAnUnreachableShopIsAskedAgain() async throws {
        let services = try await TestWorld.services(.preview, deviceClass: .iPhone)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("covers-\(UUID())")
        defer { try? FileManager.default.removeItem(at: folder) }
        let known: TitleID = "0100a1b2c3d40000"
        let unknown: TitleID = "0100f0e0d0c00000"
        let flaky: TitleID = "0100aaaabbbb0000"
        let asked = Mutex<[TitleID]>([])
        let online = Mutex(false)
        let covers = GameCovers(client: services.buildClient, folder: folder) { (title, file) async throws(Reason) -> Bool in
            asked.withLock { $0.append(title) }
            switch title {
            case known:
                do { try Data([0xFF, 0xD8, 0xFF, 0x01]).write(to: file) } catch { throw .unexpected }
                return true
            case flaky where online.withLock({ $0 }):
                do { try Data([0xFF, 0xD8, 0xFF, 0x02]).write(to: file) } catch { throw .unexpected }
                return true
            case flaky:
                throw .offline
            default:
                return false
            }
        }

        async let first = covers.shopBanner(of: known)
        async let second = covers.shopBanner(of: known)
        let (a, b) = await (first, second)
        let banner = try #require(a)
        #expect(b == banner)
        #expect(try Data(contentsOf: banner) == Data([0xFF, 0xD8, 0xFF, 0x01]))
        #expect(await covers.shopBanner(of: known) == banner)

        #expect(await covers.shopBanner(of: unknown) == nil)
        #expect(await covers.shopBanner(of: unknown) == nil)

        #expect(await covers.shopBanner(of: flaky) == nil)
        online.withLock { $0 = true }
        #expect(await covers.shopBanner(of: flaky) != nil)

        #expect(asked.withLock { $0 } == [known, unknown, flaky, flaky])
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).allSatisfy { !$0.hasSuffix(".partial") })
    }

    @Test func aGameOnlyAFriendPlaysShowsItsCoverFromAnyHostAndTheShopsArtWhenNoHostHasIt() async throws {
        let services = try await TestWorld.services(.standard, deviceClass: .iPhone)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("covers-\(UUID())")
        defer { try? FileManager.default.removeItem(at: folder) }
        let art = Data([0xFF, 0xD8, 0xFF, 0x03])
        let covers = GameCovers(client: services.buildClient, folder: folder, languages: ["en-US"]) { (_, file) async throws(Reason) -> Bool in
            do { try art.write(to: file) } catch { throw .unexpected }
            return true
        }
        let offered = FakeSamples.lanternValley
        let cover = try #require(await covers.cover(of: offered.title))
        #expect(try Data(contentsOf: cover) == FakeSamples.coverArt(of: offered))
        let elsewhere = try #require(await covers.cover(of: "0100a1b2c3d40000"))
        #expect(try Data(contentsOf: elsewhere) == art)
    }
}
