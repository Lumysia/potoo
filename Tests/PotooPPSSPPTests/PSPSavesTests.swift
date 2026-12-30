@testable import EngineStandIns
import Foundation
import PotooInterface
import PotooKeeping
import PotooNxnative
import PotooTestSupport
import Testing
@testable import PotooPPSSPP

@Suite struct PSPSavesTests {
    private let patapon = TitleID("PSP-UCUS98711"), loco = TitleID("PSP-UCES00001")

    private func found(_ files: [String], of title: TitleID? = nil) throws -> [TitleID?: [String]] {
        let stick = FileManager.default.temporaryDirectory.appendingPathComponent("stick-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: stick) }
        for file in files { try PSPStandIn.install(Data("x".utf8), at: stick.appendingPathComponent(file)) }
        let saves = PSPSaves().saves(in: stick, of: title)
        return Dictionary(uniqueKeysWithValues: saves.map { ($0.title, $0.pieces.map(\.lastPathComponent)) })
    }

    @Test func aStickHoldsASaveForEachGame() throws {
        let stick = ["PSP/SAVEDATA/UCUS98711DATA00/PARAM.SFO", "PSP/SAVEDATA/UCUS98711SYSTEM/PARAM.SFO", "PSP/SAVEDATA/UCES00001A/PARAM.SFO", "PSP/GAME/UCUS98711/PARAM.SFO", "PSP/SAVEDATA/HOMEBREW/PARAM.SFO"]
        #expect(try found(stick) == [patapon: ["UCUS98711DATA00", "UCUS98711SYSTEM"], loco: ["UCES00001A"], nil: ["HOMEBREW"]])
    }

    @Test func oneGamesSavesAreOfTheGameThePlayerNames() throws {
        #expect(try found(["UCES00001A/PARAM.SFO"], of: patapon) == [patapon: ["UCES00001A"]])
        #expect(try found(["HOMEBREW/PARAM.SFO"], of: patapon) == [patapon: ["HOMEBREW"]])
        #expect(try found(["notes.txt"], of: patapon).isEmpty)
    }

    @Test func whatAPlayerTakesAwayComesBackAsItWas() async throws {
        let game = try PSPStandIn()
        defer { game.remove() }
        let copy = game.root.appendingPathComponent("copy", isDirectory: true), out = game.root.appendingPathComponent("out", isDirectory: true)
        try ShelfOfSaves.write("day3", to: copy)
        try await game.runtime().layOutSaves(SaveCopies(title: patapon, folders: [.player: copy], player: "Ana"), in: out)
        let back = try await game.runtime().findSaves(in: out, of: nil, staging: game.root.appendingPathComponent("staging", isDirectory: true))
        let save = try #require(back.first)
        #expect(back.count == 1 && save.title == patapon && save.player == "Ana" && save.bytes == 4)
        #expect(ShelfOfSaves.text(in: SaveCopy.save(in: save.folder)) == "day3")
    }
}
