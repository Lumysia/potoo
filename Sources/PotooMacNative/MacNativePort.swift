import Foundation
import PotooInterface

extension Identifier where Tag == EngineTag {
    public static let macNative: EngineID = "macnative"
}

/// What the build host puts beside a port's app for the device that runs it. It travels inside the
/// build, in the folder `game`.
public struct MacNativePort: Codable, Hashable, Sendable {
    public static let folder = "game"
    public static let app = "Game.app"
    public static let control = "control.nacp"
    static let file = "port.json"

    /// The game's own folder among the engine's in Application Support.
    public var dataFolder: String
    /// Whether the port keeps the device's save beside the player's instead of in one folder.
    public var separatesDeviceSave: Bool

    public init(dataFolder: String, separatesDeviceSave: Bool) {
        self.dataFolder = dataFolder
        self.separatesDeviceSave = separatesDeviceSave
    }

    public func write(to folder: URL) throws(Reason) {
        do {
            try Wire.encode(self).write(to: folder.appendingPathComponent(Self.file), options: .atomic)
        } catch {
            throw Reason(error)
        }
    }

    public func canKeep(_ kinds: Set<SaveKind>) -> Bool {
        separatesDeviceSave || kinds.count < 2
    }
}

/// A port as it lies in an installed game's folder.
struct PlacedPort {
    let port: MacNativePort
    let launcher: URL

    init(in install: URL) throws(Reason) {
        let folder = Self.folder(in: install), app = folder.appendingPathComponent(MacNativePort.app, isDirectory: true)
        guard let data = try? Data(contentsOf: folder.appendingPathComponent(MacNativePort.file)) else { throw Reason.notInstalled.with(["missing": "code"]) }
        port = try Wire.decode(MacNativePort.self, from: data)
        let info = (try? Data(contentsOf: app.appendingPathComponent("Contents/Info.plist"))).flatMap { try? PropertyListSerialization.propertyList(from: $0, format: nil) as? [String: Any] }
        guard let name = info?["CFBundleExecutable"] as? String, !name.contains("/") else { throw Reason.damagedFile.with(["missing": "launcher"]) }
        launcher = app.appendingPathComponent("Contents/MacOS/\(name)")
        guard FileManager.default.isExecutableFile(atPath: launcher.path) else { throw Reason.damagedFile.with(["missing": "launcher"]) }
    }

    static func folder(in install: URL) -> URL {
        install.appendingPathComponent(MacNativePort.folder, isDirectory: true)
    }
}
