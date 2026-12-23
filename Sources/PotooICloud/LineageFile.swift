import Foundation
import PotooInterface

/// One device's save lineage file in a game's cloud folder: a header line, then one entry per
/// line with whose save it is about, appended only by that device. A file from a newer format is
/// skipped whole, so its entries count as unknown history and the saves module asks instead of
/// guessing.
public enum LineageFile {
    public static let folderName = "lineage"
    public static let fileExtension = "lineage"
    public static let format = "potoo.save-lineage"
    public static let version = 2
    /// The format from before saves were separate: bare entries of the folder's one person.
    static let jointVersion = 1

    private struct Header: Codable, Equatable {
        var format: String
        var version: Int
    }

    private struct Line: Codable {
        var owner: String
        var entry: SaveLineageEntry
    }

    /// The name an owner has in the files, the same on every device.
    public static func name(of owner: SaveOwner) -> String {
        switch owner {
        case .device: "device"
        case .person(let person): space(of: person)
        }
    }

    /// A digest of a person's id, so no file names anyone.
    static func space(of person: PersonID) -> String {
        let digest = Digest.sha256(of: Data("potoo-saves:\(person.rawValue)".utf8)).rawValue
        return "p_" + digest.drop { $0 != ":" }.dropFirst().prefix(16)
    }

    public static func name(for device: DeviceID) -> String {
        "\(device.rawValue).\(fileExtension)"
    }

    /// The bytes that start a new file.
    public static func header() throws(Reason) -> Data {
        try Wire.encode(Header(format: format, version: version)) + Data("\n".utf8)
    }

    /// The bytes appended for one entry.
    public static func line(_ entry: SaveLineageEntry, owner: SaveOwner) throws(Reason) -> Data {
        try Wire.encode(Line(owner: name(of: owner), entry: entry)) + Data("\n".utf8)
    }

    /// Adds one entry at the end of `file`, starting the file with its header. An entry an earlier
    /// append left cut short keeps its line to itself.
    public static func append(_ entry: SaveLineageEntry, owner: SaveOwner, to file: URL) throws(Reason) {
        let line = try line(entry, owner: owner), header = try header()
        do {
            if !FileManager.default.fileExists(atPath: file.path) { try header.write(to: file, options: .atomic) }
            let handle = try FileHandle(forUpdating: file)
            defer { try? handle.close() }
            let end = try handle.seekToEnd()
            if end > 0 {
                try handle.seek(toOffset: end - 1)
                let isWhole = try handle.readToEnd() == Data("\n".utf8)
                if !isWhole { try handle.write(contentsOf: Data("\n".utf8)) }
            }
            try handle.write(contentsOf: line)
        } catch {
            throw Reason(error)
        }
    }

    /// The entries of one file about `owner`'s save, as `part` of this device; empty for a file of
    /// another format or version. A line cut short by an interrupted append is skipped.
    public static func entries(in data: Data, owner: SaveOwner, as part: SavePart) -> [SaveLineageEntry] {
        let name = name(of: owner)
        return lines(in: data, version: version).compactMap { line in
            guard let line = try? Wire.decode(Line.self, from: line), line.owner == name else { return nil }
            var entry = line.entry
            entry.part = part
            return entry
        }
    }

    /// The entries of a file from before saves were separate.
    static func jointEntries(in data: Data) -> [SaveLineageEntry] {
        lines(in: data, version: jointVersion).compactMap { try? Wire.decode(SaveLineageEntry.self, from: $0) }
    }

    private static func lines(in data: Data, version: Int) -> [Data] {
        let lines = data.split(separator: UInt8(ascii: "\n"), omittingEmptySubsequences: true)
        guard let first = lines.first, let header = try? Wire.decode(Header.self, from: Data(first)), header == Header(format: format, version: version) else { return [] }
        return lines.dropFirst().map { Data($0) }
    }
}
