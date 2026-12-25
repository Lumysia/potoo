import EngineTools
import Foundation
import PotooBuildHost
import PotooInterface

public struct S2ArmConfig: Codable, Sendable {
    public typealias Release = Download

    /// It never leaves the host.
    public var keys: String
    /// The disk image of each version, by the commit it was made from.
    public var releases: [String: Release]

    public init(keys: String, releases: [String: Release]) {
        self.keys = keys
        self.releases = releases
    }

    static let environment = ToolEnvironment(path: "/usr/bin:/bin:/usr/sbin:/sbin")

    public static func read(_ file: URL) throws(Reason) -> S2ArmConfig {
        guard let config = try StoredFile<S2ArmConfig>(file).read() else { throw Reason.notFound.with(["file": file.lastPathComponent]) }
        return config
    }
}
