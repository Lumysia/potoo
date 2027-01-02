import Foundation
import PotooInterface
import PotooPSP
import PotooTestSupport
import Testing
import ZIPFoundation

struct PSPContentsTests {
    private let folder = TemporaryFolder("psp-contents")

    private func zip(_ paths: [String]) throws -> URL {
        let file = folder.url.appendingPathComponent("\(UUID().uuidString).zip")
        let archive = try Archive(url: file, accessMode: .create), data = Data("x".utf8)
        for path in paths {
            try archive.addEntry(with: path, type: .file, uncompressedSize: Int64(data.count)) { _, _ in data }
        }
        return file
    }

    private func file(_ data: Data) throws -> URL {
        let file = folder.url.appendingPathComponent(UUID().uuidString)
        try data.write(to: file)
        return file
    }

    /// A disc image whose first folder, in the sector after its description, names `holding`.
    private func disc(system: String, holding: String) -> Data {
        var about = [UInt8](repeating: 0, count: 2048)
        about[0] = 1
        about.replaceSubrange(1..<6, with: "CD001".utf8)
        about.replaceSubrange(8..<40, with: system.padding(toLength: 32, withPad: " ", startingAt: 0).utf8)
        about[158] = 17
        about[167] = 8
        return Data(count: 16 * 2048) + about + Data(holding.utf8) + Data(count: 2048 - holding.utf8.count)
    }

    @Test(arguments: [
        (["title.keys", "prod.keys"], false),
        (["89596b0248cd032837452611110074b1.nca", "6a310975542ccd4e31a869690026095c.cnmt.nca"], false),
        (["ULUS10041.iso"], false),
        (["__MACOSX/PSP/GAME/ULUS10041/PARAM.SFO"], false),
        (["PSP/GAME/ULUS10041/PARAM.SFO"], true),
        (["ULUS10041/PBOOT.PBP"], true),
    ] as [([String], Bool)])
    func aZipIsOnlyAGamesFolderFromAMemoryStick(paths: [String], belongs: Bool) throws {
        #expect(PSPContents.mayBelong(try zip(paths), to: .pspUpdate) == belongs)
    }

    @Test func aDiscHoldsAPSPGame() throws {
        #expect(PSPContents.mayBelong(try file(disc(system: "PSP GAME", holding: "")), to: .pspDisc))
        #expect(PSPContents.mayBelong(try file(disc(system: "", holding: "PSP_GAME")), to: .pspDisc))
        #expect(!PSPContents.mayBelong(try file(disc(system: "LINUX", holding: "CASPER")), to: .pspDisc))
        #expect(!PSPContents.mayBelong(try file(Data("text".utf8)), to: .pspDisc))
        #expect(PSPContents.mayBelong(try file(Data("CISO....".utf8)), to: .pspDisc))
    }

    @Test func packagesAreToldByTheirFirstBytes() throws {
        #expect(PSPContents.mayBelong(try file(Data("\0PBP....".utf8)), to: .pspPackage))
        #expect(!PSPContents.mayBelong(try file(Data("text".utf8)), to: .pspPackage))
        #expect(PSPContents.mayBelong(try file(Data("\u{7F}PKG....".utf8)), to: .pspUpdate))
        #expect(!PSPContents.mayBelong(try file(Data("xar!....".utf8)), to: .pspUpdate))
        #expect(PSPContents.mayBelong(folder.url.appendingPathComponent("gone.iso"), to: .pspDisc), "nobody knows what it is")
    }
}
