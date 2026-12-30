import Foundation
import PotooInterface

/// What the app and its notification extension have in common.
public struct BellPlace: Sendable {
    static let groupKey = "PotooAppGroup"

    public let pocket: BellPocket
    public let secrets: any BellSecrets

    public init(pocket: BellPocket, secrets: any BellSecrets) {
        self.pocket = pocket
        self.secrets = secrets
    }

    public func forget(_ player: PlayerID) {
        pocket.forget(player)
        secrets.forget(player)
    }

    #if canImport(Security)
    /// The app group this copy is built and signed with, or nil in a copy without an extension.
    public static var group: String? {
        (Bundle.main.object(forInfoDictionaryKey: groupKey) as? String).flatMap { $0.isEmpty ? nil : $0 }
    }

    public static var ofThisCopy: BellPlace? {
        guard let group, let container = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group) else { return nil }
        return BellPlace(pocket: BellPocket(folder: container.appending(path: "Bell", directoryHint: .isDirectory)), secrets: KeychainBellSecrets(group: group))
    }
    #endif
}
