import Foundation
import PotooInterface

struct ModManifest: Decodable {
    struct Network: Decodable {
        var mode: String?
        var tunnels: [String]?
    }

    static let fileName = "mod.json"
    static let newestFormat = 1

    var format: Int
    var name: String?
    var title: String?
    var gameVersions: [String]?
    var network: Network?
    var keepRunningInBackground: Bool?
    var needsSDCard: Bool?
    var saveHeldWhile: [String]?
    var startupLine: String?

    static func read(in mod: URL) -> ModManifest? {
        guard let data = try? Data(contentsOf: mod.appendingPathComponent(fileName)) else { return nil }
        return try? JSONDecoder().decode(ModManifest.self, from: data)
    }

    var needs: ModNeeds? {
        let needs = ModNeeds(
            wantsLAN: network?.mode == "lan",
            lanTunnels: (network?.tunnels ?? []).filter(Self.isPrivateRange),
            keepsRunning: keepRunningInBackground == true,
            needsStorageCard: needsSDCard == true,
            holdsSaveWhile: (saveHeldWhile ?? []).filter(Self.staysOnCard),
            startupLine: startupLine.flatMap { $0.isEmpty ? nil : $0 }
        )
        return needs == ModNeeds() ? nil : needs
    }

    private static let privateRanges: [(address: UInt32, length: Int)] = [
        (0x0A00_0000, 8), (0xAC10_0000, 12), (0xC0A8_0000, 16), (0x6440_0000, 10), (0xA9FE_0000, 16),
    ]

    private static func isPrivateRange(_ range: String) -> Bool {
        let sides = range.split(separator: "/", omittingEmptySubsequences: false)
        guard sides.count == 2, let length = Int(sides[1]), (0...32).contains(length) else { return false }
        let bytes = sides[0].split(separator: ".", omittingEmptySubsequences: false).compactMap { UInt8($0) }
        guard bytes.count == 4, sides[0].split(separator: ".", omittingEmptySubsequences: false).count == 4 else { return false }
        let address = bytes.reduce(0) { $0 << 8 | UInt32($1) }
        return privateRanges.contains { range in
            length >= range.length && address >> (32 - range.length) == range.address >> (32 - range.length)
        }
    }

    private static func staysOnCard(_ path: String) -> Bool {
        !path.isEmpty && !path.hasPrefix("/") && !path.split(separator: "/").contains("..")
    }
}
