#if os(macOS) || os(Linux)
import Foundation
import PotooGameApps
import PotooInterface
import PotooMacNative
import PotooNxnative
import PotooS2Arm
import PotooSigning
import PotooSystem

/// What Potoo starts on a Mac with each game: it starts the game, keeps and sends its saves, and ends after the last one, whether Potoo itself is open or not.
public enum SessionProgram {
    private static let wrongUse: Int32 = 64

    #if os(macOS)
    public static func run() async -> Never {
        await run { NxnativeRuntime(places: $0, signer: DeviceSigner(isRequired: false, app: .running, vault: KeychainVault(service: "game-signing"))) }
    }
    #endif

    package static func run(saves: (NxnativePlaces) -> any SharedSaves) async -> Never {
        guard let arguments = KeeperProgram.Arguments(Array(CommandLine.arguments.dropFirst())), let games = engine(arguments.engine) else { exit(wrongUse) }
        outliveTheApp()
        let logs = arguments.places.caches.appendingPathComponent("logs/session-\(arguments.engine.rawValue)", isDirectory: true)
        Log.send(to: LiveLog(folder: logs, subsystem: Bundle.main.bundleIdentifier ?? "potoo-session"))
        let log = Log("session-program")
        do throws(Reason) {
            let last = try await GameKeeper(games, places: arguments.places, saves: saves(arguments.places)).start(arguments.folder)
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

    private static func engine(_ id: EngineID) -> (any GameAppEngine)? {
        let engines: [any GameAppEngine] = [MacNativeEngine(screenshots: nil), S2ArmEngine()]
        return engines.first { $0.id == id }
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
