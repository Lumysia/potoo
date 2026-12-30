import BurrowCore
import Foundation
import PotooInterface
import Synchronization

/// Where the keys that open bells are kept, one reader per player.
public protocol BellSecrets: Sendable {
    func reader(of player: PlayerID) -> BellReader?
    func keep(_ reader: BellReader, of player: PlayerID) throws(Reason)
    func forget(_ player: PlayerID)
}

public final class MemoryBellSecrets: BellSecrets {
    private let readers = Mutex<[PlayerID: BellReader]>([:])

    public init() {}

    public func reader(of player: PlayerID) -> BellReader? { readers.withLock { $0[player] } }

    public func keep(_ reader: BellReader, of player: PlayerID) throws(Reason) { readers.withLock { $0[player] = reader } }

    public func forget(_ player: PlayerID) { readers.withLock { $0[player] = nil } }
}

#if canImport(Security)
import Security

/// The keychain under the app group. An access group of its own would become the default place of
/// every item the app saves, and hand the extension the identity's keys as well.
public struct KeychainBellSecrets: BellSecrets {
    public static let service = "bell"

    private let group: String

    public init(group: String) {
        self.group = group
    }

    private func item(of player: PlayerID) -> [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecUseDataProtectionKeychain: true, kSecAttrAccessGroup: group, kSecAttrService: Self.service, kSecAttrAccount: player.rawValue]
    }

    public func reader(of player: PlayerID) -> BellReader? {
        var found: CFTypeRef?
        guard SecItemCopyMatching(item(of: player).merging([kSecReturnData: true]) { $1 } as CFDictionary, &found) == errSecSuccess, let data = found as? Data else { return nil }
        return try? Wire.decode(BellReader.self, from: data)
    }

    public func keep(_ reader: BellReader, of player: PlayerID) throws(Reason) {
        let value: [CFString: Any] = [kSecValueData: try Wire.encode(reader), kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]
        var status = SecItemUpdate(item(of: player) as CFDictionary, value as CFDictionary)
        if status == errSecItemNotFound { status = SecItemAdd(item(of: player).merging(value) { $1 } as CFDictionary, nil) }
        guard status == errSecSuccess else { throw Reason.unexpected.with(["keychain": String(status)]) }
    }

    public func forget(_ player: PlayerID) {
        SecItemDelete(item(of: player) as CFDictionary)
    }
}
#endif
