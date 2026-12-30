import EngineTools
import Foundation
import PotooBuildHost
import PotooInterface

enum S2ArmImage {
    private struct Attached: Decodable {
        struct Volume: Decodable {
            var mountPoint: String?

            enum CodingKeys: String, CodingKey {
                case mountPoint = "mount-point"
            }
        }

        var volumes: [Volume]

        enum CodingKeys: String, CodingKey {
            case volumes = "system-entities"
        }
    }

    static let unpacking: ReleasedEngines.Unpack = { image, app throws(Reason) in
        let said = try await Tool.output("/usr/bin/hdiutil", ["attach", "-nobrowse", "-readonly", "-plist", image.path], environment: S2ArmConfig.environment)
        guard let volume = (try? PropertyListDecoder().decode(Attached.self, from: Data(said.utf8)))?.volumes.lazy.compactMap(\.mountPoint).first else {
            throw Reason.unexpected.with(["tool": "hdiutil"])
        }
        let copied: Reason?
        do throws(Reason) {
            _ = try await Tool.output("/usr/bin/ditto", ["\(volume)/S2Arm.app", app.path], environment: S2ArmConfig.environment)
            copied = nil
        } catch {
            copied = error
        }
        _ = try? await Tool.output("/usr/bin/hdiutil", ["detach", volume], environment: S2ArmConfig.environment)
        if let copied { throw copied }
    }
}
