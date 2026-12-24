import Foundation
import PotooInterface

package enum ControlPlay {
    private static let versionField = 0x3060..<0x3070
    private static let idsField = 0x30B0..<0x30F0
    private static let idSize = 8

    package static func displayVersion(in control: Data) -> String? {
        guard control.count >= versionField.upperBound else { return nil }
        let bytes = control.dropFirst(versionField.lowerBound).prefix(versionField.count).prefix { $0 != 0 }
        let text = String(decoding: bytes, as: UTF8.self).trimmingCharacters(in: .whitespaces)
        return text.isEmpty ? nil : text
    }

    static func sharedPlay(in control: Data, of title: TitleID) -> SharedPlay? {
        SharedPlay(ids: ids(in: control, of: title), version: displayVersion(in: control))
    }

    private static func ids(in control: Data, of title: TitleID) -> [String] {
        guard control.count >= idsField.upperBound else { return [] }
        let field = [UInt8](control.dropFirst(idsField.lowerBound).prefix(idsField.count))
        let ids = stride(from: 0, to: field.count, by: idSize).map { start in
            field[start..<(start + idSize)].reversed().reduce(UInt64(0)) { $0 << 8 | UInt64($1) }
        }
        let own = ids.first == 0 ? [title.rawValue.uppercased()] : []
        return own + ids.filter { $0 != 0 && $0 != .max }.map { String(format: "%016llX", $0) }
    }
}
