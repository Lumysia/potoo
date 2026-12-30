#if os(macOS) || os(Linux)
import Foundation
import PotooGameApps
import PotooICloud
import PotooInterface
import PotooMacNative
import PotooKeeping
import PotooNxnative
import PotooPPSSPP
import PotooS2Arm
import PotooSaveSync
import PotooSystem
import PotooTribesPad

/// What Potoo starts on a Mac with each game: it starts the game, keeps and sends its saves, and ends after the last one, whether Potoo itself is open or not.
public enum SessionProgram {
    private static let wrongUse: Int32 = 64

    public static func run() async -> Never {
        await run { KeptSaves(places: $0) }
    }

    package static func run(store: (EngineFolders) -> any SharedSaves) async -> Never {
        guard let arguments = KeeperProgram.Arguments(Array(CommandLine.arguments.dropFirst())) else { exit(wrongUse) }
        let saves = store(arguments.places)
        guard let games = games(of: arguments.engine, places: arguments.places, saves: saves) else { exit(wrongUse) }
        outliveTheApp()
        let logs = arguments.places.caches.appendingPathComponent("logs/session-\(arguments.engine.rawValue)", isDirectory: true)
        Log.send(to: LiveLog(folder: logs, subsystem: Bundle.main.bundleIdentifier ?? "potoo-session"))
        let log = Log("session-program")
        do throws(Reason) {
            let last = try await SessionKeeping(games, saves: saves, history: HistoryWriter(ICloudFiles()), launcher: ChildGames()).start(arguments.folder)
            log.note("session=\(arguments.folder.url.lastPathComponent) game=\(arguments.folder.readProcessID().map(String.init) ?? "-")")
            answer(nil)
            await last.value
            log.note("session=\(arguments.folder.url.lastPathComponent) done")
            exit(0)
        } catch {
            log.problem("session=\(arguments.folder.url.lastPathComponent) reason=\(error.logged)")
            answer(error)
            exit(1)
        }
    }

    private static func games(of engine: EngineID, places: EngineFolders, saves: any SharedSaves) -> (any FollowedGames)? {
        if engine == .nxnative { return NxnativeGames() }
        let engines: [any GameAppEngine] = [MacNativeEngine(screenshots: nil), PSPEngine(), S2ArmEngine(), TribesPadEngine()]
        return engines.first { $0.id == engine }.map { GameKeeper($0, places: places, saves: saves) }
    }

    private static func answer(_ refused: Reason?) {
        try? FileHandle.standardOutput.write(contentsOf: KeeperProgram.Answer(refused: refused).line)
    }

    /// A signal that is ignored stays ignored in the game this starts, which then couldn't be stopped; one that is caught doesn't.
    private static func outliveTheApp() {
        for signal in [SIGHUP, SIGINT, SIGTERM, SIGPIPE] { Foundation.signal(signal) { _ in } }
    }
}
#endif
