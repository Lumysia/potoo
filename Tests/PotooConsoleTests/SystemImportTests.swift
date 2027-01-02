import Crypto
import Foundation
import PotooInterface
import Testing
import ZIPFoundation
@testable import PotooConsole

@Suite
struct SystemImportTests {
    static let headerKey = [UInt8](0..<32)
    static let areaKey = [UInt8](repeating: 0x5A, count: 16)
    static let keysText = "header_key = \(hex(headerKey))\nkey_area_key_system_15 = \(hex(areaKey))\n"

    static func hex(_ bytes: [UInt8]) -> String {
        bytes.map { String(format: "%02x", $0) }.joined()
    }

    static func little<Value: FixedWidthInteger>(_ value: Value) -> [UInt8] {
        (0..<MemoryLayout<Value>.size).map { UInt8(truncatingIfNeeded: value >> Value($0 * 8)) }
    }

    static func entry(_ fields: [UInt8], name: String) -> [UInt8] {
        let bytes = Array(name.utf8)
        return fields + little(UInt32(bytes.count)) + bytes + [UInt8](repeating: 0, count: (4 - bytes.count % 4) % 4)
    }

    static func image(root: [UInt8], nested: [UInt8], rootName: String = "file") -> [UInt8] {
        let none = little(UInt32.max)
        let rootDirectory = entry(little(UInt32(0)) + none + little(UInt32(0x18)) + little(UInt32(0)) + none, name: "")
        let parts = entry(little(UInt32(0)) + none + none + little(UInt32(0x20 + (rootName.utf8.count + 3) / 4 * 4)) + none, name: "parts")
        let first = entry(little(UInt32(0)) + none + little(UInt64(0)) + little(UInt64(root.count)) + none, name: rootName)
        let second = entry(little(UInt32(0x18)) + none + little(UInt64(root.count)) + little(UInt64(nested.count)) + none, name: "Shape.dat")
        let directories = rootDirectory + parts, files = first + second
        let directoryTable = UInt64(0x50), fileTable = directoryTable + UInt64(directories.count), data = fileTable + UInt64(files.count)
        let header = little(UInt64(0x50)) + little(UInt64(0)) + little(UInt64(0)) + little(directoryTable) + little(UInt64(directories.count))
            + little(UInt64(0)) + little(UInt64(0)) + little(fileTable) + little(UInt64(files.count)) + little(data)
        return header + directories + files + root + nested
    }

    static func archive(title: UInt64, image: [UInt8], generation: UInt8 = 0x16, contentType: UInt8 = 4) throws -> Data {
        let contentKey = [UInt8](repeating: 0xC3, count: 16)
        var header = [UInt8](repeating: 0, count: 0xC00)
        header.replaceSubrange(0x200..<0x204, with: Array("NCA3".utf8))
        header[0x205] = contentType
        header[0x207] = 2
        header.replaceSubrange(0x210..<0x218, with: little(title))
        header[0x220] = generation
        let levelOffset = 0x40
        let padded = image + [UInt8](repeating: 0, count: (16 - image.count % 16) % 16)
        let sectors = (levelOffset + padded.count + 0x1FF) / 0x200
        header.replaceSubrange(0x240..<0x248, with: little(UInt32(6)) + little(UInt32(6 + sectors)))
        header.replaceSubrange(0x320..<0x330, with: try BlockCipher.encrypt(contentKey, key: SymmetricKey(data: areaKey)))
        header[0x403] = 3
        header[0x404] = 3
        header.replaceSubrange(0x408..<0x40C, with: Array("IVFC".utf8))
        header.replaceSubrange(0x490..<0x4A0, with: little(UInt64(levelOffset)) + little(UInt64(image.count)))
        let counter: [UInt8] = [1, 2, 3, 4, 5, 6, 7, 8]
        header.replaceSubrange(0x540..<0x548, with: counter)
        let keys = (data: SymmetricKey(data: headerKey.prefix(16)), tweak: SymmetricKey(data: headerKey.suffix(16)))
        let sealed = try BlockCipher.xts(header, keys: keys, sectorSize: 0x200, .encrypt)
        let section = [UInt8](repeating: 0, count: levelOffset) + padded
        let body = try BlockCipher.counter(Data(section), key: SymmetricKey(data: contentKey), upper: counter.reversed(), offset: 0xC00)
        return Data(sealed) + body
    }

    static func scratch() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("potoo-console-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    @Test
    func importsEveryDataArchiveAndReadsTheVersion() async throws {
        let folder = try Self.scratch()
        defer { try? FileManager.default.removeItem(at: folder) }
        let software = folder.appendingPathComponent("software", isDirectory: true)
        try FileManager.default.createDirectory(at: software.appendingPathComponent("b.nca"), withIntermediateDirectories: true)
        let shape = [UInt8]((0..<5000).map { UInt8(truncatingIfNeeded: $0 * 7) })
        try Self.archive(title: 0x0100_0000_0000_0802, image: Self.image(root: [9, 9], nested: shape), contentType: 5).write(to: software.appendingPathComponent("a.nca"))
        try Self.archive(title: 0x0100_0000_0000_0809, image: Self.image(root: [22, 1, 0, 0], nested: [1])).write(to: software.appendingPathComponent("b.nca/00"))
        try Self.archive(title: 0x0100_0000_0000_1000, image: Self.image(root: [1], nested: [1]), contentType: 0).write(to: software.appendingPathComponent("program.nca"))
        try Data("not an archive".utf8).write(to: software.appendingPathComponent("notes.nca"))
        let keys = folder.appendingPathComponent("made-up.keys")
        try Data(Self.keysText.utf8).write(to: keys)
        let system = folder.appendingPathComponent("system", isDirectory: true)
        let files = ConsoleSystemFiles(keysFile: folder.appendingPathComponent("kept/prod.keys"), systemFolder: system)

        await #expect(throws: Reason.consoleKeysNeeded) { try await files.importSystemData(from: software) }
        try await files.importKeys(from: keys)
        try await files.importSystemData(from: software)

        #expect(await files.state() == SystemFilesState(hasKeys: true, hasSystemData: true, systemVersion: "22.1.0"))
        let archives = system.appendingPathComponent("sysdata")
        #expect(try FileManager.default.contentsOfDirectory(atPath: archives.path).sorted() == ["0100000000000802", "0100000000000809"])
        #expect(try Data(contentsOf: archives.appendingPathComponent("0100000000000802/parts/Shape.dat")) == Data(shape))
        #expect(try Data(contentsOf: archives.appendingPathComponent("0100000000000802/file")) == Data([9, 9]))

        try await files.removeSystemData()
        try await files.removeKeys()
        #expect(await files.state() == SystemFilesState())
    }

    @Test
    func keepsWhatWasImportedWhenNewSoftwareNeedsNewerKeys() async throws {
        let folder = try Self.scratch()
        defer { try? FileManager.default.removeItem(at: folder) }
        let old = folder.appendingPathComponent("old", isDirectory: true), new = folder.appendingPathComponent("new", isDirectory: true)
        try FileManager.default.createDirectory(at: old, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: new, withIntermediateDirectories: true)
        try Self.archive(title: 0x0100_0000_0000_0809, image: Self.image(root: [22, 1, 0, 0], nested: [1])).write(to: old.appendingPathComponent("a.nca"))
        try Self.archive(title: 0x0100_0000_0000_0809, image: Self.image(root: [23, 0, 0, 0], nested: [1]), generation: 0x17).write(to: new.appendingPathComponent("a.nca"))
        let keys = folder.appendingPathComponent("made-up.keys")
        try Data(Self.keysText.utf8).write(to: keys)
        let files = ConsoleSystemFiles(keysFile: folder.appendingPathComponent("prod.keys"), systemFolder: folder.appendingPathComponent("system"))
        try await files.importKeys(from: keys)
        try await files.importSystemData(from: old)

        await #expect(throws: Reason.consoleKeysTooOld.with(["generation": "22"])) { try await files.importSystemData(from: new) }
        await #expect(throws: Reason.notSystemSoftware) { try await files.importSystemData(from: folder.appendingPathComponent("system")) }
        #expect(await files.state().systemVersion == "22.1.0")
    }

    @Test
    func readsKeysAndSystemSoftwareOutOfAZip() async throws {
        let folder = try Self.scratch()
        defer { try? FileManager.default.removeItem(at: folder) }
        let packed = folder.appendingPathComponent("Dump/Software", isDirectory: true)
        try FileManager.default.createDirectory(at: packed.appendingPathComponent("b.nca"), withIntermediateDirectories: true)
        try Self.archive(title: 0x0100_0000_0000_0802, image: Self.image(root: [9, 9], nested: [1])).write(to: packed.appendingPathComponent("a.NCA"))
        try Self.archive(title: 0x0100_0000_0000_0809, image: Self.image(root: [22, 1, 0, 0], nested: [1])).write(to: packed.appendingPathComponent("b.nca/00"))
        try Data("title = 00\n".utf8).write(to: packed.appendingPathComponent("a.keys"))
        try Data(Self.keysText.utf8).write(to: packed.appendingPathComponent("prod.keys"))
        let zip = folder.appendingPathComponent("dump.zip"), empty = folder.appendingPathComponent("empty.zip"), other = folder.appendingPathComponent("dump.rar")
        try FileManager.default.zipItem(at: folder.appendingPathComponent("Dump"), to: zip)
        try FileManager.default.zipItem(at: packed.appendingPathComponent("a.keys"), to: empty)
        try Data("not a zip".utf8).write(to: other)
        let system = folder.appendingPathComponent("system", isDirectory: true)
        let files = ConsoleSystemFiles(keysFile: folder.appendingPathComponent("kept/prod.keys"), systemFolder: system)

        await #expect(throws: Reason.notConsoleKeys) { try await files.importKeys(from: empty) }
        try await files.importKeys(from: zip)
        #expect(try Data(contentsOf: folder.appendingPathComponent("kept/prod.keys")) == Data(Self.keysText.utf8))
        try await files.importSystemData(from: zip)
        #expect(await files.state() == SystemFilesState(hasKeys: true, hasSystemData: true, systemVersion: "22.1.0"))
        await #expect(throws: Reason.notSystemSoftware) { try await files.importSystemData(from: empty) }
        await #expect(throws: Reason.archiveUnreadable) { try await files.importSystemData(from: other) }
        let broken = folder.appendingPathComponent("broken.zip"), damaged = Reason.archiveDamaged.with(["error": "missingEndOfCentralDirectoryRecord"])
        let whole = try Data(contentsOf: zip)
        try whole.prefix(whole.count / 2).write(to: broken)
        await #expect(throws: damaged) { try await files.importKeys(from: broken) }
        await #expect(throws: damaged) { try await files.importSystemData(from: broken) }
        #expect(try FileManager.default.contentsOfDirectory(atPath: system.path) == ["sysdata"])
        #expect(try FileManager.default.contentsOfDirectory(atPath: system.appendingPathComponent("sysdata").path).sorted() == ["0100000000000802", "0100000000000809"])
    }

    @Test
    func refusesAFileThatIsNotAKeysFile() async throws {
        let folder = try Self.scratch()
        defer { try? FileManager.default.removeItem(at: folder) }
        let other = folder.appendingPathComponent("notes.txt")
        try Data("header_key = 1234\nhello".utf8).write(to: other)
        let files = ConsoleSystemFiles(keysFile: folder.appendingPathComponent("prod.keys"), systemFolder: folder.appendingPathComponent("system"))
        await #expect(throws: Reason.notConsoleKeys) { try await files.importKeys(from: other) }
        #expect(await files.state().hasKeys == false)
    }

    @Test
    func refusesAnImageWhoseNamesLeaveTheFolder() throws {
        let folder = try Self.scratch()
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("a.nca")
        try Self.archive(title: 0x0100_0000_0000_0802, image: Self.image(root: [1], nested: [2], rootName: "..")).write(to: file)
        let archive = try ContentArchive(file, keys: try ConsoleKeys(Data(Self.keysText.utf8)))
        defer { archive.close() }
        #expect(throws: ContentArchive.Failure.unreadable) { try FileImage(archive) }
    }
}
