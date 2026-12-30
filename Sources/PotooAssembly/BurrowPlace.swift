#if canImport(Darwin)
import BurrowCore
import Foundation
import PotooAppModel
import PotooBell
import PotooInterface
import PotooSystem
import Security

enum BurrowPlace {
    static func configuration(_ place: PlayerPlace, storage: LiveStorage) -> BurrowConfiguration {
        BurrowConfiguration(
            folder: place.burrowFolder,
            secrets: place.holdsFileSecrets ? .files : secrets,
            identityName: place.identityName,
            fileRoots: fileRoots(storage: storage),
            bellHosts: BellWays.knownHosts.union([BellRelay.ofThisCopy?.url.host()].compactMap(\.self))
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
