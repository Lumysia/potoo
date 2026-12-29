import Foundation

/// The chunks a device still needs for the games it prepares, in the order it fetches them,
/// kept in its installs folder where a Mac it is cabled to reads it. The Mac writes each chunk
/// it holds into the chunk's download folder, as `partName` while it writes and `wholeName`
/// once it reaches the end; while it writes, the cable is the chunk's only source.
public struct CableWantList: Codable, Hashable, Sendable {
    public struct Want: Codable, Hashable, Sendable {
        public var digest: Digest
        public var size: Int64
        /// The chunk's download folder, relative to the folder the list is in.
        public var folder: String
        /// Where the cable starts writing: the device holds every byte before it.
        public var from: Int64

        public init(digest: Digest, size: Int64, folder: String, from: Int64) {
            self.digest = digest
            self.size = size
            self.folder = folder
            self.from = from
        }
    }

    public var wants: [Want]

    public init(wants: [Want]) {
        self.wants = wants
    }

    public static let fileName = "cable.json"
    /// The app whose container holds the list.
    public static let appBundle = "io.github.lumysia.potoo"
    /// Whether an installed app is Potoo under the name a sideloading app gave it: AltStore and
    /// SideStore keep the app's own identifier and add the signer's team after a dot.
    public static func isRenamedApp(_ bundle: String) -> Bool {
        bundle.hasPrefix(appBundle + ".")
    }

    /// The installs folder inside an iPhone's or iPad's app container, where the list lives.
    public static let containerFolder = "Library/Application Support/Potoo/installs"
    public static let partName = "cable.part"
    public static let wholeName = "cable"
    /// The Darwin notification a device posts after it rewrites its list.
    public static let changed = "io.github.lumysia.potoo.cable-wants"
}
