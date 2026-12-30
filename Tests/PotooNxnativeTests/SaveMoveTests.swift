#if canImport(Darwin)
import Foundation
import NxnativeSaveSync
import PotooInterface
import Testing
@testable import PotooKeeping
@testable import PotooNxnative

/// A shelf with a second place its saves can sync with, laid out like the first.
private struct TwoPlaces {
    static let mine = SavePart.player(.primary)

    let shelf: Shelf
    let old: SaveCloudPlace
    let new: SaveCloudPlace

    init() throws {
        shelf = try Shelf()
        old = try shelf.cloud([.primary: Shelf.ana])
        let game = shelf.root.appendingPathComponent("picked/\(shelf.title.rawValue)", isDirectory: true)
        let device = game.appendingPathComponent("\(SaveStems.stem(of: Shelf.ana))/\(shelf.title.rawValue)", isDirectory: true)
        try FileManager.default.createDirectory(at: device, withIntermediateDirectories: true)
        new = SaveCloudPlace(folder: game, people: [.primary: Shelf.ana], device: SaveCloudPlace.Device(owner: Shelf.ana, folder: device))
    }

    func digest(in place: SaveCloudPlace, _ part: SavePart = mine) throws -> Digest? {
        try shelf.store.report(of: shelf.title, part: part, cloud: place).cloud?.digest
    }

    func play(_ text: String, sendingTo place: SaveCloudPlace) throws -> Digest {
        try shelf.place(text, in: "save")
        let there = try digest(in: place)
        #expect(try shelf.store.send(of: shelf.title, part: Self.mine, cloud: place, over: there))
        return try #require(try digest(in: place))
    }

    func bring(_ digest: Digest, from old: SaveCloudPlace, to new: SaveCloudPlace, over known: Digest?) throws -> Bool {
        try shelf.store.bring(digest, of: shelf.title, part: Self.mine, from: old, to: new, over: known)
    }
}

@Suite(.serialized, .timeLimit(.minutes(1))) struct SaveMoveTests {
    @Test func aSaveIsCopiedAndTheOldPlaceKeepsItsOwn() throws {
        let places = try TwoPlaces()
        defer { places.shelf.remove() }
        let day1 = try places.play("day 1", sendingTo: places.old)
        let before = try places.shelf.contents(of: places.shelf.oldCloud)
        #expect(try places.bring(day1, from: places.old, to: places.new, over: nil))
        #expect(try places.digest(in: places.new) == day1)
        #expect(try places.shelf.contents(of: places.shelf.oldCloud) == before)
        #expect(try places.shelf.contents(of: places.shelf.store.places.caches).keys.filter { $0.hasPrefix("carrying-") }.isEmpty)
    }

    @Test func onlyTheSaveThatWasSeenIsReplaced() throws {
        let places = try TwoPlaces()
        defer { places.shelf.remove() }
        let day1 = try places.play("day 1", sendingTo: places.new)
        let day2 = try places.play("day 2", sendingTo: places.old)
        #expect(throws: Reason.cloudChanged) { try places.bring(day1, from: places.old, to: places.new, over: day1) }
        #expect(try !places.bring(day2, from: places.old, to: places.new, over: nil))
        #expect(try !places.bring(day2, from: places.old, to: places.new, over: day2))
        #expect(try places.digest(in: places.new) == day1)
        #expect(try places.bring(day2, from: places.old, to: places.new, over: day1))
        #expect(try places.digest(in: places.new) == day2)
    }

    @Test func aDamagedSaveIsNeitherCopiedNorReplaced() throws {
        let places = try TwoPlaces()
        defer { places.shelf.remove() }
        _ = try places.play("day 1", sendingTo: places.new)
        let day2 = try places.play("day 2", sendingTo: places.old)
        func damage(_ place: SaveCloudPlace) throws -> (URL, Data) {
            let file = try places.shelf.store.cloudFile(of: places.shelf.title, part: TwoPlaces.mine, in: place), whole = try Data(contentsOf: file)
            try whole.dropLast(40).write(to: file)
            return (file, whole)
        }
        let (there, whole) = try damage(places.new)
        #expect(throws: Reason.damagedFile.with(["save": "cloud"])) { try places.bring(day2, from: places.old, to: places.new, over: nil) }
        #expect(try Data(contentsOf: there) == whole.dropLast(40))
        try whole.write(to: there)
        _ = try damage(places.old)
        #expect(throws: Reason.damagedFile.with(["save": "cloud"])) { try places.bring(day2, from: places.old, to: places.new, over: nil) }
        #expect(try Data(contentsOf: there) == whole)
    }

    @Test func theNextSaveGoesToTheNewPlace() throws {
        let places = try TwoPlaces(), shelf = places.shelf
        defer { shelf.remove() }
        let day1 = try places.play("day 1", sendingTo: places.old)
        #expect(try places.bring(day1, from: places.old, to: places.new, over: nil))
        let day2 = try places.play("day 2", sendingTo: places.new)
        #expect(day2 != day1)
        #expect(try places.digest(in: places.old) == day1)
        try shelf.place("day 3", in: "save")
        #expect(try shelf.store.send(of: shelf.title, part: TwoPlaces.mine, cloud: places.new, over: day2))
        #expect(try shelf.store.report(of: shelf.title, part: TwoPlaces.mine, cloud: places.new).local?.digest == places.digest(in: places.new))
    }

    @Test func anEmptyNewPlaceTakesTheSaveAndAnUnseenOneStays() throws {
        let places = try TwoPlaces(), shelf = places.shelf
        defer { shelf.remove() }
        _ = try places.play("day 1", sendingTo: places.old)
        #expect(try shelf.store.send(of: shelf.title, part: TwoPlaces.mine, cloud: places.new, over: nil))
        let theirs = try #require(try places.digest(in: places.new))

        let fresh = try TwoPlaces()
        defer { fresh.shelf.remove() }
        _ = try fresh.play("elsewhere", sendingTo: fresh.old)
        let file = try fresh.shelf.store.cloudFile(of: shelf.title, part: TwoPlaces.mine, in: fresh.new)
        try FileManager.default.copyItem(at: try shelf.store.cloudFile(of: shelf.title, part: TwoPlaces.mine, in: places.new), to: file)
        #expect(try !fresh.shelf.store.send(of: shelf.title, part: TwoPlaces.mine, cloud: fresh.new, over: nil))
        #expect(try fresh.digest(in: fresh.new) == theirs)
    }

    /// The save the device agreed on vanished from the place it is in, which the next start asks about.
    @Test func aSaveThatVanishedIsNotSentAgainUnasked() throws {
        let places = try TwoPlaces(), shelf = places.shelf
        defer { shelf.remove() }
        _ = try places.play("day 1", sendingTo: places.old)
        try FileManager.default.removeItem(at: try shelf.store.cloudFile(of: shelf.title, part: TwoPlaces.mine, in: places.old))
        try shelf.place("day 2", in: "save")
        #expect(try !shelf.store.send(of: shelf.title, part: TwoPlaces.mine, cloud: places.old, over: nil))
        #expect(try places.digest(in: places.old) == nil)
    }
}
#endif
