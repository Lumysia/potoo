import Foundation

/// The one wire format for everything Potoo sends through Burrow or stores as bytes:
/// JSON with sorted keys, and dates rounded to whole milliseconds since 1970, so equal values
/// give equal bytes and a decoded value encodes to the same bytes again.
public enum Wire {
    public static func encode<Value: Encodable>(_ value: Value) throws(Reason) -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .custom { date, encoder in
            var container = encoder.singleValueContainer()
            try container.encode(Int64((date.timeIntervalSince1970 * 1000).rounded()))
        }
        encoder.dataEncodingStrategy = .base64
        do {
            return try encoder.encode(value)
        } catch {
            throw Reason.encodingFailed.with(["type": String(describing: Value.self)])
        }
    }

    public static func decode<Value: Decodable>(_ type: Value.Type, from data: Data) throws(Reason) -> Value {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            Date(timeIntervalSince1970: Double(try decoder.singleValueContainer().decode(Int64.self)) / 1000)
        }
        decoder.dataDecodingStrategy = .base64
        do {
            return try decoder.decode(type, from: data)
        } catch {
            throw Reason.malformed
        }
    }
}
