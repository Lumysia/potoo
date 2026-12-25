import Foundation
import PotooInterface
import Testing
@testable import PotooNxnative

private final class Title {
    let folder: URL
    var holder: DeviceSaveHolder { DeviceSaveHolder(live: folder.appendingPathComponent("save_device", isDirectory: true)) }
    private let manager = FileManager.default

    init() throws {
        folder = manager.temporaryDirectory.appendingPathComponent("potoo-holder-\(UUID().uuidString)", isDirectory: true)
        try manager.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    deinit { try? manager.removeItem(at: folder) }

    func play(_ text: String) throws {
        for suffix in SaveCopy.allPieces {
            let piece = SaveCopy.piece(suffix, of: holder.live)
            if ["", "-backups"].contains(suffix) {
                try manager.createDirectory(at: piece, withIntermediateDirectories: true)
                try Data("\(text)\(suffix)".utf8).write(to: piece.appendingPathComponent("main.dat"))
            } else {
                try Data("\(text)\(suffix)".utf8).write(to: piece)
            }
        }
    }

    /// What is in place, nil when nothing is, and "mixed" when the pieces are not one save's.
    func played() -> String? {
        let found = SaveCopy.allPieces.map { suffix -> String? in
            let piece = SaveCopy.piece(suffix, of: holder.live), isFolder = ["", "-backups"].contains(suffix)
            return (try? String(contentsOf: isFolder ? piece.appendingPathComponent("main.dat") : piece, encoding: .utf8)).map { String($0.dropLast(suffix.count)) }
        }
        return Set(found).count == 1 ? found[0] : "mixed"
    }

    func files() -> [String: Data] {
        let paths = (try? manager.subpathsOfDirectory(atPath: folder.path)) ?? []
        return Dictionary(uniqueKeysWithValues: paths.compactMap { path in (try? Data(contentsOf: folder.appendingPathComponent(path))).map { (path, $0) } })
    }
}

@Suite struct DeviceSaveHolderTests {
    @Test func eachHolderFindsTheirSaveWithAllThatIsBesideIt() throws {
        let title = try Title()
        try title.play("ana")
        #expect(!title.holder.isNoted)
        #expect(try title.holder.isHeld(by: "ana", first: "ana"))
        #expect(title.holder.isNoted)
        #expect(try !title.holder.isHeld(by: "ben", first: "ana"))
        try title.holder.hold(for: "ben", first: "ana")
        #expect(title.played() == nil)
        try title.play("ben")
        for name in ["ana", "ben", "ana", "ana"] {
            try title.holder.hold(for: name, first: "ana")
            #expect(try title.holder.isHeld(by: name, first: "ana"))
            #expect(title.played() == name)
        }
    }

    @Test func aSaveNobodyIsNotedForIsTheFirstPlayers() throws {
        let title = try Title()
        try title.play("ana")
        try title.holder.hold(for: "ben", first: "ana")
        #expect(title.played() == nil)
        try title.holder.hold(for: "ana", first: "ana")
        #expect(title.played() == "ana")
    }

    /// Every step of a change of holder is one file operation, so each stop is a folder with only
    /// the first of them done.
    @Test(arguments: 0...14, ["ana", "ben", "cleo"])
    func aChangeCutShortAnywhereLosesAndMixesNothing(after moves: Int, then name: String) throws {
        let title = try Title()
        try title.play("ana")
        try title.holder.hold(for: "ben", first: "ana")
        try title.play("ben")

        let manager = FileManager.default, live = title.holder.live
        let parked = live.path + "-of"
        func move(_ suffix: String, from source: String, to target: String) throws {
            try manager.createDirectory(atPath: URL(fileURLWithPath: target).deletingLastPathComponent().path, withIntermediateDirectories: true)
            try manager.moveItem(atPath: source + suffix, toPath: target + suffix)
        }
        func note(_ text: String) throws { try Data(text.utf8).write(to: URL(fileURLWithPath: live.path + ".holder")) }
        var steps: [() throws -> Void] = [{ try note(#"{"holder":"ben","next":"ana","isParked":false}"#) }]
        steps += SaveCopy.allPieces.map { suffix in { try move(suffix, from: live.path, to: "\(parked)/ben/save_device") } }
        steps.append { try note(#"{"holder":"ben","next":"ana","isParked":true}"#) }
        steps += SaveCopy.allPieces.map { suffix in { try move(suffix, from: "\(parked)/ana/save_device", to: live.path) } }
        for step in steps.prefix(moves) { try step() }

        #expect(try title.holder.isHeld(by: name, first: "ana") == (moves == 0 && name == "ben"))
        try title.holder.hold(for: name, first: "ana")
        #expect(title.played() == (name == "cleo" ? nil : name))
        for other in ["ben", "ana"] {
            try title.holder.hold(for: other, first: "ana")
            #expect(title.played() == other)
        }
        #expect(title.files().count == SaveCopy.allPieces.count * 2 + 1)
    }

    @Test func aNoteThatCannotBeReadMovesNothing() throws {
        let title = try Title()
        try title.play("ana")
        try Data("{".utf8).write(to: title.folder.appendingPathComponent("save_device.holder"))
        let before = title.files()
        #expect(throws: Reason.damagedFile.with(["save": "holder"])) { try title.holder.hold(for: "ben", first: "ana") }
        #expect(title.files() == before)
    }

    @Test func identitiesNeverAppearInFolderNames() {
        #expect(DeviceSaveHolder.name(of: "person") == SaveStems.stem(of: "person"))
        #expect(DeviceSaveHolder.name(of: nil) == "shared")
    }
}
