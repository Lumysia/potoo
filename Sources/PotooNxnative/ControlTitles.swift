import Foundation
import ZIPFoundation

package enum ControlTitles {
    enum Format: UInt8 {
        case plain = 0
        case compressed = 1
    }

    static let entrySize = 0x300
    static let nameSize = 0x200
    static let areaSize = 0x3000
    static let formatOffset = 0x3215
    static let inflatedSize = 32 * entrySize

    package static func read(_ control: Data) -> [(tag: String, title: String)] {
        guard let entries = entries(in: [UInt8](control)) else { return [] }
        return zip(ControlLanguages.all, stride(from: 0, to: entries.count, by: entrySize)).compactMap { language, start in
            let field = entries[start..<(start + nameSize)].prefix { $0 != 0 }
            guard let title = String(bytes: field, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty else { return nil }
            return (language.tag, title)
        }
    }

    private static func entries(in control: [UInt8]) -> [UInt8]? {
        guard control.count > formatOffset, let format = Format(rawValue: control[formatOffset]) else { return nil }
        let area = control[..<areaSize]
        switch format {
        case .plain:
            return Array(area)
        case .compressed:
            let size = Int(area[0]) | Int(area[1]) << 8
            return inflate(Data(area.dropFirst(2).prefix(size)))
        }
    }

    private static func inflate(_ deflated: Data) -> [UInt8]? {
        var inflated: [UInt8] = []
        do {
            _ = try Data.decompress(size: Int64(deflated.count), bufferSize: inflatedSize + 1, skipCRC32: true) { position, size in
                let chunk = deflated.dropFirst(Int(position)).prefix(size)
                guard !chunk.isEmpty else { throw CocoaError(.fileReadCorruptFile) }
                return Data(chunk)
            } consumer: { chunk in
                inflated += chunk
                guard inflated.count <= inflatedSize else { throw CocoaError(.fileReadCorruptFile) }
            }
        } catch {
            return nil
        }
        return inflated.count == inflatedSize ? inflated : nil
    }
}
