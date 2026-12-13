import Foundation
import Testing
@testable import PotooConvert

@Suite struct PropertyListTests {
    @Test func everyValueKindKeepsItsType() throws {
        let snap = Snap()
        let tree = snap.scratch
        tree.plist("p.plist", ["flag": true, "off": false, "whole": 1, "zero": 0, "real": 1.0, "half": 0.5, "text": "x", "blob": Data([1, 2, 3]), "list": ["a", 2], "map": ["k": "v"]])
        let values = try #require(PropertyList.read(tree.url("p.plist")))
        #expect(values["flag"] == .bool(true))
        #expect(values["off"] == .bool(false))
        #expect(values["whole"] == .integer(1))
        #expect(values["zero"] == .integer(0))
        #expect(values["real"] == .real(1))
        #expect(values["half"] == .real(0.5))
        #expect(values["text"] == .string("x"))
        #expect(values["blob"] == .data(Data([1, 2, 3])))
        #expect(values["list"] == .array([.string("a"), .integer(2)]))
        #expect(values["map"] == .dictionary(["k": .string("v")]))
    }

    @Test func binaryPropertyListsAreReadToo() throws {
        let snap = Snap()
        let data = try PropertyListSerialization.data(fromPropertyList: ["a": 1, "b": true], format: .binary, options: 0)
        let url = snap.scratch.url("b.plist")
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url)
        #expect(PropertyList.read(url) == ["a": .integer(1), "b": .bool(true)])
    }

    @Test func jsonInsideADataValueIsDecodedWithItsTypes() throws {
        let value = PlistValue.data(jsonData(["on": true, "n": 3, "x": 0.5, "s": "t", "list": [1, 2]]))
        #expect(value.decodedJSON == .dictionary(["on": .bool(true), "n": .integer(3), "x": .real(0.5), "s": .string("t"), "list": .array([.integer(1), .integer(2)])]))
        #expect(PlistValue.string("x").decodedJSON == nil)
    }

    @Test func aValueSurvivesAJSONRoundTrip() throws {
        let value = PlistValue.dictionary(["a": .bool(true), "b": .integer(2), "c": .real(2.5), "d": .string("s"), "e": .array([.string("x")])])
        let again = try JSONDecoder().decode(PlistValue.self, from: JSONEncoder().encode(value))
        #expect(again == value)
    }
}
