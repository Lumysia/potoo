import Foundation
import PotooInterface

extension Identifier where Tag == EngineTag {
    public static let macNative: EngineID = "macnative"
}

public struct MacNativePort: Codable, Hashable, Sendable {
    public static let folder = "game"
    public static let app = "Game.app"
    public static let control = "control.nacp"
    static let file = "port.json"

    public var dataFolder: String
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
