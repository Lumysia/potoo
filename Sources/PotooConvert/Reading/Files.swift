import Foundation

#if canImport(Darwin)
import Darwin
#endif

enum Files {
    static func exists(_ url: URL) -> Bool {
        FileManager.default.fileExists(atPath: url.path)
    }

    static func kind(_ url: URL) -> FileAttributeType? {
        (try? FileManager.default.attributesOfItem(atPath: url.path))?[.type] as? FileAttributeType
    }

    static func isDirectory(_ url: URL) -> Bool { kind(url) == .typeDirectory }

    static func isRegular(_ url: URL) -> Bool { kind(url) == .typeRegular }

    static func names(in directory: URL) -> [String] {
        let listed = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
        return listed.sorted { Array($0.utf8).lexicographicallyPrecedes(Array($1.utf8)) }
    }

    static func data(_ url: URL) -> Data? {
        isRegular(url) ? try? Data(contentsOf: url) : nil
    }

    static func folder(named title: String, in parent: URL) -> URL {
        let match = names(in: parent).first { $0.uppercased() == title.uppercased() }
        return parent.appendingPathComponent(match ?? title.uppercased())
    }

    static func text(_ url: URL) -> String? {
        data(url).flatMap { String(data: $0, encoding: .utf8) }
    }

    static func modified(_ url: URL) -> Date? {
        (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
    }

    static func seconds(_ date: Date) -> Int64 { Int64(date.timeIntervalSince1970.rounded(.down)) }

    static func size(_ url: URL) -> Int64? {
        ((try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? NSNumber)?.int64Value
    }

    static func isEvicted(_ url: URL) -> Bool {
        #if canImport(Darwin)
        var info = stat()
        guard lstat(url.path, &info) == 0 else { return false }
        return info.st_flags & UInt32(SF_DATALESS) != 0
        #else
        return false
        #endif
    }

    static let readsGuestNames: Bool = {
        #if canImport(Darwin)
        true
        #else
        false
        #endif
    }()

    static func guestName(at url: URL, attribute: String) -> Data {
        #if canImport(Darwin)
        let length = getxattr(url.path, attribute, nil, 0, 0, XATTR_NOFOLLOW)
        guard length > 0 else { return Data() }
        var buffer = [UInt8](repeating: 0, count: length)
        let got = getxattr(url.path, attribute, &buffer, length, 0, XATTR_NOFOLLOW)
        return got > 0 ? Data(buffer.prefix(got)) : Data()
        #else
        return Data()
        #endif
    }

    static func relativePath(of url: URL, under root: URL) -> String {
        let base = root.standardizedFileURL.path
        let path = url.standardizedFileURL.path
        guard path.hasPrefix(base) else { return path }
        var trimmed = String(path.dropFirst(base.count))
        while trimmed.hasPrefix("/") { trimmed.removeFirst() }
        return trimmed
    }
}
