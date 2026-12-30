import Foundation

/// Potoo's own keychain items, by the access group and service they were saved under.
public protocol KeychainItems: Sendable {
    /// The access group this copy's own items are saved in, nil where it has none or the keychain
    /// can't be read yet.
    func ownGroup() -> String?
    func services(in group: String) -> [String]
    func remove(service: String, in group: String)
}

/// The system deletes an app's files with the app but keeps its keychain items, so a new install
/// would find the identity of the one before it.
public struct KeychainLeftovers: Sendable {
    public static let signing = "game-signing"
    static let identities = "burrow."

    private let items: any KeychainItems
    private let bundle: String
    private let shared: SharedItems?

    /// `shared` is what this copy saved in a group its extension reads too.
    public init(items: any KeychainItems, bundle: String, shared: SharedItems? = nil) {
        self.items = items
        self.bundle = bundle
        self.shared = shared
    }

    public struct SharedItems: Sendable {
        let group: String
        let service: String

        public init(group: String, service: String) {
            self.group = group
            self.service = service
        }
    }

    /// A group that isn't named after this copy alone may hold another app's items, and is left as
    /// it is.
    @discardableResult
    public func clear() -> [String] {
        if let shared { items.remove(service: shared.service, in: shared.group) }
        guard let group = items.ownGroup(), let dot = group.firstIndex(of: "."), group[group.index(after: dot)...] == bundle else { return [] }
        let services = Set(items.services(in: group)).filter { $0 == Self.signing || $0.hasPrefix(Self.identities) }.sorted()
        for service in services { items.remove(service: service, in: group) }
        return services
    }
}

#if canImport(Security)
import Security

public struct SystemKeychainItems: KeychainItems {
    public init() {}

    private var passwords: [CFString: Any] { [kSecClass: kSecClassGenericPassword, kSecUseDataProtectionKeychain: true] }

    public func ownGroup() -> String? {
        let name = UUID().uuidString
        let probe = passwords.merging([kSecAttrService: "potoo.group-probe", kSecAttrAccount: name]) { $1 }
        let adding: [CFString: Any] = [kSecValueData: Data(), kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly, kSecReturnAttributes: true]
        var added: CFTypeRef?
        guard SecItemAdd(probe.merging(adding) { $1 } as CFDictionary, &added) == errSecSuccess else { return nil }
        SecItemDelete(probe as CFDictionary)
        return (added as? [String: Any])?[kSecAttrAccessGroup as String] as? String
    }

    public func services(in group: String) -> [String] {
        var found: CFTypeRef?
        let query: [CFString: Any] = [kSecAttrAccessGroup: group, kSecMatchLimit: kSecMatchLimitAll, kSecReturnAttributes: true]
        guard SecItemCopyMatching(passwords.merging(query) { $1 } as CFDictionary, &found) == errSecSuccess else { return [] }
        return (found as? [[String: Any]] ?? []).compactMap { $0[kSecAttrService as String] as? String }
    }

    public func remove(service: String, in group: String) {
        SecItemDelete(passwords.merging([kSecAttrAccessGroup: group, kSecAttrService: service]) { $1 } as CFDictionary)
    }
}
#endif
