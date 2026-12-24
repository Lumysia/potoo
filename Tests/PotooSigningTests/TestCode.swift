import Foundation
@testable import PotooSigning

/// The smallest files the signer takes for a library or a program: a header, `__TEXT`, `__LINKEDIT`.
enum TestCode {
    static let linkedit = 0x8000

    static func bytes(program: Bool = false, tail: Int = 1003, room: Bool = true) -> Data {
        var data = Data(count: linkedit + tail)
        for index in 0x4000..<data.count { data[index] = UInt8(truncatingIfNeeded: index &* 31) }
        let words: [UInt32] = [MachO.magic, 0x0100_000C, 0, program ? 2 : 6, 2, 152 + 72, 0x85, 0]
        for (index, word) in words.enumerated() { data.set(word, at: index * 4) }
        segment("__TEXT", at: 32, offset: 0, size: UInt64(linkedit), sections: 1, in: &data)
        data.replaceSubrange(104..<110, with: Data("__text".utf8))
        data.set(UInt64(16), at: 104 + 40)
        data.set(UInt32(room ? 0x4000 : 264), at: 104 + 48)
        segment("__LINKEDIT", at: 184, offset: UInt64(linkedit), size: UInt64(tail), sections: 0, in: &data)
        return data
    }

    private static func segment(_ name: String, at command: Int, offset: UInt64, size: UInt64, sections: UInt32, in data: inout Data) {
        data.set(MachO.segmentCommand, at: command)
        data.set(72 + sections * 80, at: command + 4)
        data.replaceSubrange((command + 8)..<(command + 8 + name.utf8.count), with: Data(name.utf8))
        data.set(offset, at: command + 24)
        data.set((size + 0x3FFF) / 0x4000 * 0x4000, at: command + 32)
        data.set(offset, at: command + 40)
        data.set(size, at: command + 48)
        data.set(sections, at: command + 64)
    }
}

final class Workspace {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("potoo-signing-\(UUID().uuidString)", isDirectory: true)

    init() throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    deinit { try? FileManager.default.removeItem(at: root) }

    func write(_ data: Data, _ path: String) throws -> URL {
        let file = root.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: file)
        return file
    }

    func info(_ executable: String) throws -> Data {
        try PropertyListSerialization.data(fromPropertyList: ["CFBundleExecutable": executable, "CFBundleIdentifier": "org.example.lantern", "CFBundleName": "Lantern Valley"], format: .xml, options: 0)
    }

    func framework() throws -> URL {
        _ = try write(try info("DmGame"), "DmGame.framework/Info.plist")
        _ = try write(TestCode.bytes(), "DmGame.framework/DmGame")
        _ = try write(Data("tables".utf8), "DmGame.framework/tables.bin")
        _ = try write(Data("name".utf8), "DmGame.framework/fr.lproj/InfoPlist.strings")
        return root.appendingPathComponent("DmGame.framework")
    }

    func app() throws -> URL {
        _ = try write(try info("nxnative"), "Game.app/Contents/Info.plist")
        _ = try write(TestCode.bytes(program: true), "Game.app/Contents/MacOS/nxnative")
        _ = try write(TestCode.bytes(program: true, tail: 5000), "Game.app/Contents/MacOS/dmhost")
        _ = try write(Data("icon".utf8), "Game.app/Contents/Resources/AppIcon.icns")
        return root.appendingPathComponent("Game.app")
    }
}
