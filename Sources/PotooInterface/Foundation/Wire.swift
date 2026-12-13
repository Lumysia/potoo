import Foundation

/// The one wire format for everything Potoo sends through Burrow or stores as bytes:
/// JSON with sorted keys and dates in whole milliseconds, so equal values give equal bytes.
public enum Wire {
    public static func encode<Value: Encodable>(_ value: Value) throws(Reason) -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .millisecondsSince1970
        encoder.dataEncodingStrategy = .base64
        do {
            return try encoder.encode(value)
        } catch {
            throw Reason("encoding-failed", ["type": String(describing: Value.self)])
        }
    }

    public static func decode<Value: Decodable>(_ type: Value.Type, from data: Data) throws(Reason) -> Value {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .millisecondsSince1970
        decoder.dataDecodingStrategy = .base64
        do {
            return try decoder.decode(type, from: data)
        } catch {
            throw Reason.malformed
        }
    }
}
