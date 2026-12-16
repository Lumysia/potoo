import Foundation

/// A JSON value whose objects keep the order their members were written in, which Foundation's
/// readers drop. A cheat source lists a build's cheats as members, and their order is the
/// author's.
indirect enum OrderedValue: Equatable {
    case string(String)
    case object([(key: String, value: OrderedValue)])
    case other

    static func == (left: OrderedValue, right: OrderedValue) -> Bool {
        switch (left, right) {
        case (.string(let a), .string(let b)): a == b
        case (.object(let a), .object(let b)): a.count == b.count && zip(a, b).allSatisfy { $0.key == $1.key && $0.value == $1.value }
        case (.other, .other): true
        default: false
        }
    }

    var members: [(key: String, value: OrderedValue)] {
        if case .object(let members) = self { members } else { [] }
    }

    init?(json: Data) {
        var reader = Reader(bytes: Array(json))
        guard let value = reader.value(), reader.atEnd else { return nil }
        self = value
    }

    private struct Reader {
        let bytes: [UInt8]
        var index = 0
        var depth = 0

        var atEnd: Bool {
            mutating get {
                skipSpace()
                return index == bytes.count
            }
        }

        mutating func skipSpace() {
            while index < bytes.count, [0x20, 0x09, 0x0A, 0x0D].contains(bytes[index]) { index += 1 }
        }

        mutating func take(_ byte: UInt8) -> Bool {
            skipSpace()
            guard index < bytes.count, bytes[index] == byte else { return false }
            index += 1
            return true
        }

        mutating func value() -> OrderedValue? {
            skipSpace()
            guard index < bytes.count, depth < 64 else { return nil }
            switch bytes[index] {
            case UInt8(ascii: "\""):
                return string().map(OrderedValue.string)
            case UInt8(ascii: "{"):
                index += 1
                depth += 1
                defer { depth -= 1 }
                var members: [(key: String, value: OrderedValue)] = []
                if take(UInt8(ascii: "}")) { return .object(members) }
                repeat {
                    skipSpace()
                    guard let key = string(), take(UInt8(ascii: ":")), let value = value() else { return nil }
                    members.append((key, value))
                } while take(UInt8(ascii: ","))
                return take(UInt8(ascii: "}")) ? .object(members) : nil
            case UInt8(ascii: "["):
                index += 1
                depth += 1
                defer { depth -= 1 }
                if take(UInt8(ascii: "]")) { return .other }
                repeat {
                    guard value() != nil else { return nil }
                } while take(UInt8(ascii: ","))
                return take(UInt8(ascii: "]")) ? .other : nil
            default:
                let start = index
                while index < bytes.count, !Array(",}] \t\r\n".utf8).contains(bytes[index]) { index += 1 }
                return index > start ? .other : nil
            }
        }

        mutating func string() -> String? {
            guard index < bytes.count, bytes[index] == UInt8(ascii: "\"") else { return nil }
            let start = index
            index += 1
            while index < bytes.count, bytes[index] != UInt8(ascii: "\"") {
                index += bytes[index] == UInt8(ascii: "\\") ? 2 : 1
            }
            guard index < bytes.count else { return nil }
            index += 1
            return try? JSONDecoder().decode(String.self, from: Data(bytes[start..<index]))
        }
    }
}
