import Foundation
import PotooInterface

struct ModManifest: Decodable {
    static let fileName = "mod.json"
    static let newestFormat = 1

    var format: Int
    var name: String?
    var title: String?
    var gameVersions: [String]?
    var keepRunningInBackground: Bool?
    var needsSDCard: Bool?
    var saveHeldWhile: [String]?

    static func read(in mod: URL) -> ModManifest? {
        guard let data = try? Data(contentsOf: mod.appendingPathComponent(fileName)) else { return nil }
        return try? JSONDecoder().decode(ModManifest.self, from: data)
    }

    var needs: ModNeeds? {
        let needs = ModNeeds(
            keepsRunning: keepRunningInBackground == true,
            needsStorageCard: needsSDCard == true,
            holdsSaveWhile: (saveHeldWhile ?? []).filter(Self.staysOnCard)
        )
        return needs == ModNeeds() ? nil : needs
    }

    private static func staysOnCard(_ path: String) -> Bool {
        !path.isEmpty && !path.hasPrefix("/") && !path.split(separator: "/").contains("..")
    }
}
