import Foundation
import PotooInterface
import ZIPFoundation

/// What a file must hold to be worth showing to the engine's reader, told without the engine. Other
/// things share its endings: a PC's disc image, a Mac's installer, any `.zip` at all.
public enum PSPContents {
    private static let sector = 2048, volume = 16 * 2048, longestFolder = 1 << 20

    /// False only for a file the engine would find no game, update or add-on in. One that can't be
    /// opened may be anything.
    public static func mayBelong(_ file: URL, to format: PackageFormat) -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: file) else { return true }
        defer { try? handle.close() }
        let start = read(handle, at: 0, 8)
        switch format {
        case .pspDisc: return starts(start, ["CISO", "ZISO", "MComprHD", "\0PBP"]) || isDisc(handle)
        case .pspPackage: return starts(start, ["\0PBP"])
        case .pspUpdate: return starts(start, ["\u{7F}PKG"]) || starts(start, ["PK"]) && isStickFolder(file)
        default: return true
        }
    }

    private static func isDisc(_ handle: FileHandle) -> Bool {
        let about = [UInt8](read(handle, at: volume, sector))
        guard about.count == sector, about[1..<6].elementsEqual("CD001".utf8) else { return false }
        if String(decoding: about[8..<40], as: UTF8.self).contains("PSP GAME") { return true }
        let root = number(about[158..<162]), length = number(about[166..<170])
        return read(handle, at: root * sector, min(length, longestFolder)).range(of: Data("PSP_GAME".utf8)) != nil
    }

    /// A game's folder from a memory stick is named by its disc id.
    private static func isStickFolder(_ file: URL) -> Bool {
        guard let archive = try? Archive(url: file, accessMode: .read) else { return false }
        return archive.contains { entry in
            let folders = entry.path.split(separator: "/").dropLast()
            return entry.type == .file && folders.first != "__MACOSX" && folders.contains { PSPCode.isDisc(String($0)) }
        }
    }

    private static func read(_ handle: FileHandle, at place: Int, _ count: Int) -> Data {
        guard (try? handle.seek(toOffset: UInt64(place))) != nil else { return Data() }
        return (try? handle.read(upToCount: count)) ?? Data()
    }

    private static func starts(_ data: Data, _ marks: [String]) -> Bool { marks.contains { data.starts(with: $0.utf8) } }

    private static func number(_ bytes: ArraySlice<UInt8>) -> Int { bytes.reversed().reduce(0) { $0 << 8 | Int($1) } }
}
