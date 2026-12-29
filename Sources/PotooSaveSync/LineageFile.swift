import Foundation
import PotooInterface

public enum LineageFile {
    public static let folderName = "lineage"
    public static let fileExtension = "lineage"
    public static let format = "potoo.save-lineage"
    public static let version = 2
    static let jointVersion = 1

    private struct Header: Codable, Equatable {
        var format: String
        var version: Int
    }

    private struct Line: Codable {
        var owner: String
        var entry: SaveLineageEntry
    }

    public static func name(of owner: SaveOwner) -> String {
        switch owner {
        case .device(let person): "\(space(of: person))/\(unownedDevice)"
        case .person(let person): space(of: person)
        }
    }

    static let unownedDevice = "device"

    static func space(of person: PersonRef) -> String {
        let digest = Digest.sha256(of: Data("potoo-saves:\(person.rawValue)".utf8)).rawValue
        return "p_" + digest.drop { $0 != ":" }.dropFirst().prefix(16)
    }

    public static func name(for device: DeviceRef) -> String {
        "\(device.rawValue).\(fileExtension)"
    }

    /// Whether a sync tool put this file beside the one it is named after. What can be read in it counts, but nobody writes it, so nobody would mend it.
    static func isCopy(_ file: URL, among files: [URL]) -> Bool {
        let folder = file.deletingLastPathComponent().path, name = file.deletingPathExtension().lastPathComponent
        return files.contains { other in
            let original = other.deletingPathExtension().lastPathComponent
            guard other.deletingLastPathComponent().path == folder, name.hasPrefix(original) else { return false }
            return name.dropFirst(original.count).wholeMatch(of: copyMark) != nil
        }
    }

    /// `mac 2`, `mac (1)`, `mac (conflicted copy …)`, `mac.sync-conflict-…`, `mac_conflict-…`, `mac.Conflict`.
    private static var copyMark: Regex<Substring> { /(?i: \d+| \(.+\)|\.sync-conflict-.+|[._]conflict(?:[-. ].*)?)/ }

    public static func header() throws(Reason) -> Data {
        try Wire.encode(Header(format: format, version: version)) + Data("\n".utf8)
    }

    public static func line(_ entry: SaveLineageEntry, owner: SaveOwner) throws(Reason) -> Data {
        try Wire.encode(Line(owner: name(of: owner), entry: entry)) + Data("\n".utf8)
    }

    public static func append(_ entries: [SaveLineageEntry], owner: SaveOwner, to file: URL) throws(Reason) {
        let header = try header()
        do {
            let lines = try entries.map { try line($0, owner: owner) }
            if !FileManager.default.fileExists(atPath: file.path) { try header.write(to: file, options: .atomic) }
            let handle = try FileHandle(forUpdating: file)
            defer { try? handle.close() }
            let written = try handle.readToEnd() ?? Data()
            guard !isInAnotherFormat(written) else { throw Reason.needsNewerApp }
            let new = lines.filter { written.range(of: $0) == nil }
            guard !new.isEmpty else { return }
            let end = written.lastIndex(of: UInt8(ascii: "\n")).map { $0 + 1 } ?? 0
            let tail = Data(written[end...])
            if isEntry(tail) {
                try handle.write(contentsOf: Data("\n".utf8))
            } else if !tail.isEmpty {
                try handle.truncate(atOffset: UInt64(end))
            }
            try handle.write(contentsOf: (end == 0 ? header : Data()) + new.joined())
        } catch {
            throw Reason(error)
        }
    }

    public static func entries(in data: Data, owner: SaveOwner, as part: SavePart) -> [SaveLineageEntry] {
        entries(in: data, named: name(of: owner), as: part)
    }

    /// Leaves only the lines that can be read. A file in a newer format stays as it is.
    static func mend(_ file: URL) throws {
        let written = try Data(contentsOf: file)
        guard !isInAnotherFormat(written) else { return }
        let kept = lines(of: written).filter(isEntry).flatMap { $0 + Data("\n".utf8) }
        try (header() + kept).write(to: file, options: .atomic)
    }

    private static func isInAnotherFormat(_ data: Data) -> Bool {
        guard let first = lines(of: data).first, let header = try? Wire.decode(Header.self, from: first) else { return false }
        return header != Header(format: format, version: version)
    }

    /// Whether this Potoo can read every line.
    static func isWhole(_ data: Data) -> Bool {
        let lines = lines(of: data)
        switch lines.first.flatMap({ try? Wire.decode(Header.self, from: $0) }) {
        case Header(format: format, version: version): return lines.dropFirst().allSatisfy(isEntry)
        case Header(format: format, version: jointVersion): return lines.dropFirst().allSatisfy { (try? Wire.decode(SaveLineageEntry.self, from: $0)) != nil }
        default: return false
        }
    }

    private static func isEntry(_ line: Data) -> Bool {
        (try? Wire.decode(Line.self, from: line)) != nil
    }

    static func unownedDeviceEntries(in data: Data) -> [SaveLineageEntry] {
        entries(in: data, named: unownedDevice, as: .device)
    }

    private static func entries(in data: Data, named name: String, as part: SavePart) -> [SaveLineageEntry] {
        lines(in: data, version: version).compactMap { line in
            guard let line = try? Wire.decode(Line.self, from: line), line.owner == name else { return nil }
            var entry = line.entry
            entry.part = part
            return entry
        }
    }

    static func jointEntries(in data: Data) -> [SaveLineageEntry] {
        lines(in: data, version: jointVersion).compactMap { try? Wire.decode(SaveLineageEntry.self, from: $0) }
    }

    private static func lines(in data: Data, version: Int) -> [Data] {
        let lines = lines(of: data)
        guard let first = lines.first, let header = try? Wire.decode(Header.self, from: first), header == Header(format: format, version: version) else { return [] }
        return Array(lines.dropFirst())
    }

    private static func lines(of data: Data) -> [Data] {
        data.split(separator: UInt8(ascii: "\n"), omittingEmptySubsequences: true).map { Data($0) }
    }
}
