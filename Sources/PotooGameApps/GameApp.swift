import Foundation
import PotooInterface
import PotooNxnative

package protocol GameAppEngine: Sendable {
    var id: EngineID { get }
    var minimumOS: OSVersion { get }
    /// What it can do besides what every game app can.
    var capabilities: Set<Capability> { get }

    func game(in install: URL, title: URL) throws(Reason) -> any GameApp
    func home(_ name: String, title: URL) -> any GameAppHome
    func control(in install: URL) -> URL
    func caches(title: URL) -> [URL]
}

package protocol GameApp: Sendable {
    var home: any GameAppHome { get }

    func canKeep(_ kinds: Set<SaveKind>) -> Bool
    func saveFolder(of part: SavePart, kinds: Set<SaveKind>, user: String) -> String
    func launch(_ players: [GamePlayer], inheriting environment: [String: String]) throws(Reason) -> GameLaunch
}

package protocol GameAppHome: Sendable {
    var name: String { get }
    var saves: URL { get }
    var previous: URL { get }
    var logs: [URL] { get }
    var firstFrame: String { get }
    var quitsWhenAsked: Bool { get }
    var keepsSavesWhole: Bool { get }

    func prepare() throws(Reason)
    func live(_ save: PlayedSave) -> URL?
    func refusedSave() -> String?
    func exit(of pid: Int32) -> ExitRecord?
    /// `folders` hold game files, the first winning.
    func lay(mods folders: [URL]) throws(Reason)
    func lay(cheats folder: URL?, of build: GameBuildID) throws(Reason)
}

extension GameAppHome {
    package func lay(mods folders: [URL]) throws(Reason) {}
    package func lay(cheats folder: URL?, of build: GameBuildID) throws(Reason) {}
}

package struct GamePlayer: Hashable, Sendable {
    package var id: String
    package var name: String
    package var isPlaying: Bool

    package static func bytes(of id: String) -> Data {
        let halves = [id.suffix(16), id.prefix(16)].map { (UInt64($0, radix: 16) ?? 0).littleEndian }
        return halves.withUnsafeBytes { Data($0) }
    }
}

package struct GameLaunch: Codable, Hashable, Sendable {
    package var program: URL
    package var arguments: [String]
    package var environment: [String: String]
    package var output: URL?

    package init(program: URL, arguments: [String] = [], environment: [String: String], output: URL? = nil) {
        self.program = program
        self.arguments = arguments
        self.environment = environment
        self.output = output
    }
}
