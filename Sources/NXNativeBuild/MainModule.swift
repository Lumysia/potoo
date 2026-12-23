import Foundation
import PotooInterface

/// The build id of a game's main code module, as the code bundle's `Info.plist` carries it
/// (`DMBuildID`): what cheats are chosen by.
enum MainModule {
    static func buildID(infoPlist file: URL) throws(Reason) -> GameBuildID {
        guard let plist = plist(at: file) else { throw Reason.notFound.with(["file": "Info.plist"]) }
        guard let id = plist["DMBuildID"] as? String, !id.isEmpty else {
            throw Reason.notFound.with(["key": "DMBuildID"])
        }
        return GameBuildID(id)
    }

    /// The game a Mac app plays, as the engine writes it into every app it packs (`DMTitleID`).
    static func title(of application: URL) -> TitleID? {
        (plist(at: application.appending(path: "Contents/Info.plist"))?["DMTitleID"] as? String).map { TitleID($0) }
    }

    private static func plist(at file: URL) -> [String: Any]? {
        guard let data = try? Data(contentsOf: file) else { return nil }
        return try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
    }
}
