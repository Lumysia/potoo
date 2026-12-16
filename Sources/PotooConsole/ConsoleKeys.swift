import Crypto
import CryptoExtras
import Foundation
import PotooInterface

/// A console's keys file: `name = hex` lines. Values stay in memory only for the import that
/// needs them and never reach a log or an error.
struct ConsoleKeys: Sendable {
    enum KeyArea: Int, CaseIterable, Sendable {
        case application, ocean, system

        var name: String {
            switch self {
            case .application: "application"
            case .ocean: "ocean"
            case .system: "system"
            }
        }
    }

    private static let headerKey = "header_key"
    private let values: [String: [UInt8]]

    init(_ text: Data) throws(Reason) {
        var values: [String: [UInt8]] = [:]
        for line in String(decoding: text, as: UTF8.self).split(whereSeparator: \.isNewline) {
            let parts = line.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            guard parts.count == 2, let bytes = Self.bytes(hex: parts[1]) else { continue }
            values[parts[0].lowercased()] = bytes
        }
        guard values[Self.headerKey]?.count == 32 else { throw Reason.notConsoleKeys }
        self.values = values
    }

    var header: (data: SymmetricKey, tweak: SymmetricKey) {
        let key = values[Self.headerKey]!
        return (SymmetricKey(data: key.prefix(16)), SymmetricKey(data: key.suffix(16)))
    }

    /// The key that unwraps a content archive's own keys, for the archive's key area and key
    /// generation: the file's own, or derived from the master key of that generation.
    func keyAreaKey(_ area: KeyArea, generation: Int) -> SymmetricKey? {
        let suffix = String(format: "%02x", generation)
        if let key = values["key_area_key_\(area.name)_\(suffix)"], key.count == 16 { return SymmetricKey(data: key) }
        guard let master = values["master_key_\(suffix)"], master.count == 16,
              let source = values["key_area_key_\(area.name)_source"], source.count == 16,
              let kekSource = values["aes_kek_generation_source"], kekSource.count == 16,
              let keySource = values["aes_key_generation_source"], keySource.count == 16 else { return nil }
        guard let kek = try? BlockCipher.decrypt(kekSource, key: SymmetricKey(data: master)),
              let wrapped = try? BlockCipher.decrypt(source, key: SymmetricKey(data: kek)),
              let key = try? BlockCipher.decrypt(keySource, key: SymmetricKey(data: wrapped)) else { return nil }
        return SymmetricKey(data: key)
    }

    private static func bytes(hex: String) -> [UInt8]? {
        guard hex.count.isMultiple(of: 2), !hex.isEmpty else { return nil }
        var bytes: [UInt8] = []
        bytes.reserveCapacity(hex.count / 2)
        var high: UInt8?
        for character in hex {
            guard let digit = character.hexDigitValue else { return nil }
            if let first = high {
                bytes.append(first << 4 | UInt8(digit))
                high = nil
            } else {
                high = UInt8(digit)
            }
        }
        return bytes
    }
}
