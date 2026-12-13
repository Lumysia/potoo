import Foundation

public enum PlistValue: Hashable, Sendable {
    case string(String)
    case bool(Bool)
    case integer(Int)
    case real(Double)
    case date(Date)
    case data(Data)
    case array([PlistValue])
    case dictionary([String: PlistValue])

    public var string: String? {
        if case .string(let value) = self { value } else { nil }
    }

    public var bool: Bool? {
        switch self {
        case .bool(let value): value
        case .integer(let value) where value == 0 || value == 1: value == 1
        case .string(let value) where value == "1" || value == "0": value == "1"
        default: nil
        }
    }

    public var number: Double? {
        switch self {
        case .integer(let value): Double(value)
        case .real(let value): value
        case .string(let value): Double(value)
        default: nil
        }
    }

    public var dictionary: [String: PlistValue]? {
        if case .dictionary(let value) = self { value } else { nil }
    }

    public var array: [PlistValue]? {
        if case .array(let value) = self { value } else { nil }
    }

    public var text: String {
        switch self {
        case .string(let value): value
        case .bool(let value): value ? "true" : "false"
        case .integer(let value): String(value)
        case .real(let value): value == value.rounded() && abs(value) < 1e15 ? String(Int(value)) : String(value)
        case .date(let value): ISO8601DateFormatter().string(from: value)
        case .data(let value): "<\(value.count) bytes>"
        case .array(let items): "[" + items.map(\.text).joined(separator: ", ") + "]"
        case .dictionary(let items): "{" + items.keys.sorted().map { "\($0): \(items[$0]!.text)" }.joined(separator: ", ") + "}"
        }
    }

    public var decodedJSON: PlistValue? {
        guard case .data(let data) = self else { return nil }
        return try? JSONDecoder().decode(PlistValue.self, from: data)
    }

    init?(plist: Any) {
        if type(of: plist) == Bool.self, let value = plist as? Bool {
            self = .bool(value)
            return
        }
        switch plist {
        case let value as String: self = .string(value)
        case let value as Date: self = .date(value)
        case let value as Data: self = .data(value)
        case let value as NSNumber:
            #if canImport(Darwin)
            if CFGetTypeID(value) == CFBooleanGetTypeID() {
                self = .bool(value.boolValue)
                return
            }
            #endif
            let type = String(cString: value.objCType)
            self = type == "d" || type == "f" ? .real(value.doubleValue) : .integer(value.intValue)
        case let value as [Any]: self = .array(value.compactMap(PlistValue.init(plist:)))
        case let value as [String: Any]: self = .dictionary(value.compactMapValues(PlistValue.init(plist:)))
        default: return nil
        }
    }
}

extension PlistValue: Codable {
    public init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let value = try? container.decode(Bool.self) { self = .bool(value) } else if let value = try? container.decode(Int.self) { self = .integer(value) } else if let value = try? container.decode(Double.self) { self = .real(value) } else if let value = try? container.decode(String.self) { self = .string(value) } else if let value = try? container.decode([PlistValue].self) { self = .array(value) } else { self = .dictionary(try container.decode([String: PlistValue].self)) }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .string(let value): try container.encode(value)
        case .bool(let value): try container.encode(value)
        case .integer(let value): try container.encode(value)
        case .real(let value): try container.encode(value)
        case .date(let value): try container.encode(ISO8601DateFormatter().string(from: value))
        case .data(let value): try container.encode(value.base64EncodedString())
        case .array(let value): try container.encode(value)
        case .dictionary(let value): try container.encode(value)
        }
    }
}

enum PropertyList {
    static func read(_ url: URL) -> [String: PlistValue]? {
        guard let data = Files.data(url), let object = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any] else { return nil }
        return object.compactMapValues(PlistValue.init(plist:))
    }
}
