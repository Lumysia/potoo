import Foundation
import PotooInterface

/// One device's save lineage file in a game's cloud folder: a header line, then one entry per
/// line, appended only by that device. A file from a newer format is skipped whole, so its
/// entries count as unknown history and the saves module asks instead of guessing.
public enum LineageFile {
    public static let folderName = "lineage"
    public static let fileExtension = "lineage"
    public static let format = "potoo.save-lineage"
    public static let version = 1

    private struct Header: Codable, Equatable {
        var format: String
        var version: Int
    }

    public static func name(for device: DeviceID) -> String {
        "\(device.rawValue).\(fileExtension)"
    }

    /// The bytes that start a new file.
    public static func header() throws(Reason) -> Data {
        try Wire.encode(Header(format: format, version: version)) + Data("\n".utf8)
    }

    /// The bytes appended for one entry.
    public static func line(_ entry: SaveLineageEntry) throws(Reason) -> Data {
        try Wire.encode(entry) + Data("\n".utf8)
    }

    /// The entries of one file; empty for a file of another format or a newer version. A line
    /// cut short by an interrupted append is skipped.
    public static func entries(in data: Data) -> [SaveLineageEntry] {
        let lines = data.split(separator: UInt8(ascii: "\n"), omittingEmptySubsequences: true)
        guard let first = lines.first, let header = try? Wire.decode(Header.self, from: Data(first)), header.format == format, header.version <= version else { return [] }
        return lines.dropFirst().compactMap { try? Wire.decode(SaveLineageEntry.self, from: Data($0)) }
    }
}
