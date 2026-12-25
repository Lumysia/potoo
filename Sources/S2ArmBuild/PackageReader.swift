import Foundation
import PotooBuildHost
import PotooInterface

/// What the engine's own reader says a game file holds.
struct PackageReader {
    struct Package: Decodable {
        var baseId: String
        var version: Int64
        var type: SourceDescription.Kind
        var display: String
        var names: [String: String]
        var icon: String
        var guestIsa: String
        var guestAddressSpace: Int

        var game: TitleID { TitleID(baseId) }
        var runs: Bool { guestIsa != "aarch32" && [-1, 1, 3].contains(guestAddressSpace) }

        var description: SourceDescription {
            SourceDescription(
                title: game, kind: type, version: version,
                covers: icon.isEmpty ? [:] : ["en-US": URL(filePath: icon)],
                displayVersion: display.isEmpty ? nil : display,
                names: Dictionary(names.map { ($0.key == "en" ? "en-US" : $0.key, $0.value) }, uniquingKeysWith: { first, _ in first })
            )
        }
    }

    private struct Answer: Decodable {
        var packages: [Package]
    }

    private static let unreadable: Int32 = 3

    let app: S2ArmApp
    let keys: String

    func read(_ file: URL, icons: URL) async throws(Reason) -> Package? {
        let said = try await Tool.output(app.reader.path, [keys, "--inspect", file.path, icons.path], environment: S2ArmConfig.environment, success: [0, Self.unreadable])
        guard !said.isEmpty else { return nil }
        guard let packages = try? JSONDecoder().decode(Answer.self, from: Data(said.utf8)).packages else { throw Reason.unexpected.with(["tool": "nx_unpack"]) }
        return [.base, .update, .dlc].lazy.compactMap { kind in packages.first { $0.type == kind } }.first
    }
}
