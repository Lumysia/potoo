#if canImport(Darwin)
import BurrowCore
import Foundation
import PotooInterface
import PotooSystem
import Security

enum BurrowPlace {
    static let identityName = "potoo"

    static func configuration(root: URL, storage: LiveStorage) -> BurrowConfiguration {
        BurrowConfiguration(
            folder: root.appendingPathComponent("Burrow", isDirectory: true),
            secrets: secrets,
            identityName: identityName,
            fileRoots: fileRoots(storage: storage)
        )
    }

    static func fileRoots(storage: LiveStorage) -> [String: URL] {
        Dictionary(uniqueKeysWithValues: AppFolder.allCases.map { ($0.rawValue, storage.folder($0)) })
    }

    static var secrets: SecretStorage {
        #if os(macOS)
        guard let task = SecTaskCreateFromSelf(nil), SecTaskCopyValueForEntitlement(task, "com.apple.application-identifier" as CFString, nil) != nil else { return .files }
        #endif
        return .keychain(accessGroup: nil)
    }
}
#endif
