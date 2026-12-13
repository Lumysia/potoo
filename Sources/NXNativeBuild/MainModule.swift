import Foundation
import PotooInterface

/// The build id of a game's main code module, as the code bundle's `Info.plist` carries it
/// (`DMBuildID`): what cheats and achievement rules are chosen by.
enum MainModule {
    static func buildID(infoPlist file: URL) throws(Reason) -> GameBuildID {
        guard let data = try? Data(contentsOf: file) else { throw Reason.notFound.with(["file": "Info.plist"]) }
        let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
        guard let id = plist?["DMBuildID"] as? String, !id.isEmpty else {
            throw Reason.notFound.with(["key": "DMBuildID"])
        }
        return GameBuildID(id)
    }
}
