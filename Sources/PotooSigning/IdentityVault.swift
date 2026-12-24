import Foundation
import PotooInterface

/// A certificate and its private key as they are kept.
public struct KeptIdentity: Codable, Sendable {
    public var certificate: Data
    public var key: Data
    /// Issuers that came with the certificate.
    public var issuers: [Data]
}

public protocol IdentityVault: Sendable {
    func load() throws(Reason) -> KeptIdentity?
    func save(_ identity: KeptIdentity) throws(Reason)
    func remove() throws(Reason)
}

#if canImport(Darwin)
import Security

/// This device only: never synced, backed up to another device or shared with another app. It opens
/// after the first unlock, since a download that ends while the device is locked is signed too.
public struct KeychainVault: IdentityVault {
    private let service: String

    public init(service: String) {
        self.service = service
    }

    private var item: [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: "identity", kSecUseDataProtectionKeychain: true]
    }

    private func failed(_ status: OSStatus) -> Reason {
        Reason.signingFailed.with(["keychain": String(status)])
    }

    public func load() throws(Reason) -> KeptIdentity? {
        var found: CFTypeRef?
        let status = SecItemCopyMatching(item.merging([kSecReturnData: true]) { $1 } as CFDictionary, &found)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = found as? Data else { throw failed(status) }
        return try? PropertyListDecoder().decode(KeptIdentity.self, from: data)
    }

    public func save(_ identity: KeptIdentity) throws(Reason) {
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        guard let data = try? encoder.encode(identity) else { throw .encodingFailed }
        let value: [CFString: Any] = [kSecValueData: data, kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]
        var status = SecItemUpdate(item as CFDictionary, value as CFDictionary)
        if status == errSecItemNotFound { status = SecItemAdd(item.merging(value) { $1 } as CFDictionary, nil) }
        guard status == errSecSuccess else { throw failed(status) }
    }

    public func remove() throws(Reason) {
        let status = SecItemDelete(item as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw failed(status) }
    }
}

extension KeptIdentity {
    /// Reads a `.p12` file.
    public init(pkcs12 data: Data, password: String) throws(Reason) {
        var options: [CFString: Any] = [kSecImportExportPassphrase: password]
        #if os(macOS)
        options[kSecImportToMemoryOnly] = true
        #endif
        var items: CFArray?
        let status = SecPKCS12Import(data as CFData, options as CFDictionary, &items)
        if status == errSecAuthFailed || status == errSecPkcs12VerifyFailure { throw .signingPasswordWrong }
        guard status == errSecSuccess, let found = (items as? [[CFString: Any]])?.first, let value = found[kSecImportItemIdentity] else { throw .signingCertificateUnreadable }
        let identity = value as! SecIdentity
        var certificate: SecCertificate?
        var key: SecKey?
        guard SecIdentityCopyCertificate(identity, &certificate) == errSecSuccess, let certificate,
              SecIdentityCopyPrivateKey(identity, &key) == errSecSuccess, let key,
              let bytes = SecKeyCopyExternalRepresentation(key, nil) as Data? else { throw .signingCertificateUnreadable }
        let chain = found[kSecImportItemCertChain] as? [SecCertificate] ?? []
        self.init(certificate: SecCertificateCopyData(certificate) as Data, key: bytes, issuers: chain.map { SecCertificateCopyData($0) as Data })
    }
}
#endif
