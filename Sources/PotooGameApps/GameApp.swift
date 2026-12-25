import Foundation
import PotooInterface
import PotooNxnative

/// An engine that makes every game a Mac app of its own. It says where a game keeps things and how
/// it is started; `GameAppRuntime` does the rest the same for all of them.
package protocol GameAppEngine: Sendable {
    var id: EngineID { get }
    var minimumOS: OSVersion { get }

    /// The game an install holds. `title` is the folder kept for the title across its builds.
    func game(in install: URL, title: URL) throws(Reason) -> any GameApp
    /// The home a session was started with, by the name it had.
    func home(_ name: String, title: URL) -> any GameAppHome
    func control(in install: URL) -> URL
    /// What the engine makes again when it is deleted.
    func caches(title: URL) -> [URL]
}

package protocol GameApp: Sendable {
    var home: any GameAppHome { get }

    func canKeep(_ kinds: Set<SaveKind>) -> Bool
    /// Where a save goes among the home's `saves`; `user` is its player, or the one who plays.
    func saveFolder(of part: SavePart, kinds: Set<SaveKind>, user: String) -> String
    func launch(_ players: [GamePlayer], inheriting environment: [String: String]) throws(Reason) -> GameLaunch
}

/// The folders a game is started with, apart from those of a copy that runs without Potoo.
package protocol GameAppHome: Sendable {
    var name: String { get }
    var saves: URL { get }
    /// The saves a start replaced, one generation of them.
    var previous: URL { get }
    var logs: [URL] { get }
    /// What a log says once the first frame is shown.
    var firstFrame: String { get }
    /// Whether the game has to be asked to quit to finish writing its save; a signal does otherwise.
    var quitsWhenAsked: Bool { get }
    /// Whether a save on disk is whole even when the game fails while writing the next one.
    var keepsSavesWhole: Bool { get }

    func prepare() throws(Reason)
    /// Where the running game writes a save, once it is there.
    func live(_ save: PlayedSave) -> URL?
    /// The file in which the engine says it couldn't read a save it was given.
    func refusedSave() -> String?
    /// How a game nobody waited for ended, where the engine writes that down.
    func exit(of pid: Int32) -> ExitRecord?
}

package struct GamePlayer: Hashable, Sendable {
    /// The console's user id, 32 hex digits.
    package var id: String
    package var name: String
    package var isPlaying: Bool

    /// The id as the console stores it, its last byte first.
    package static func bytes(of id: String) -> Data {
        let halves = [id.suffix(16), id.prefix(16)].map { (UInt64($0, radix: 16) ?? 0).littleEndian }
        return halves.withUnsafeBytes { Data($0) }
    }
}

package struct GameLaunch: Hashable, Sendable {
    package var program: URL
    package var arguments: [String]
    package var environment: [String: String]
    /// Where what the game prints goes, when it is worth reading.
    package var output: URL?

    package init(program: URL, arguments: [String] = [], environment: [String: String], output: URL? = nil) {
        self.program = program
        self.arguments = arguments
        self.environment = environment
        self.output = output
    }
}
