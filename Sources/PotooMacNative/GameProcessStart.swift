#if os(macOS) || os(Linux)
import Foundation
import PotooInterface
import PotooNxnative
import Synchronization

#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

struct PlayedGame: Sendable {
    static let patience: Duration = .seconds(30)

    let pid: Int32
    let isRunning: @Sendable () -> Bool

    /// The game finishes writing its save when it is asked to quit, not when it is signalled.
    func stop() async {
        if await GameProcess.quit(pid) {
            let end = ContinuousClock.now + Self.patience
            while isRunning(), ContinuousClock.now < end { try? await Task.sleep(for: .milliseconds(200)) }
        }
        if isRunning() { kill(pid, SIGTERM) }
    }

    static func start(_ launcher: URL, environment: [String: String], alive: AliveLock, exited: @escaping @Sendable (ExitRecord) -> Void) throws(Reason) -> PlayedGame {
        guard FileManager.default.isExecutableFile(atPath: launcher.path) else { throw Reason.notInstalled.with(["missing": "launcher"]) }
        let held = try alive.hold()
        defer { try? held.close() }
        let process = Process()
        process.executableURL = launcher
        process.environment = environment
        process.standardInput = held
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        process.terminationHandler = { process in
            let record = ExitRecord(kind: process.terminationReason == .uncaughtSignal ? .signalled : .exited, status: process.terminationStatus, at: Date())
            alive.released { exited(record) }
        }
        do {
            try process.run()
        } catch {
            throw Reason.launchFailed.with(["phase": "spawn"])
        }
        return PlayedGame(pid: process.processIdentifier) { alive.isHeld }
    }
}

enum GameEnvironment {
    private static let owned = ["TOTK_", "PSV_", "MNG_", "DM_"]
    private static let languages = ["ja", "en-US", "fr", "de", "it", "es", "ko", "nl", "pt", "ru", "en-GB", "fr-CA", "es-419", "zh-Hans", "zh-Hant", "pt-BR"]

    static func make(_ home: GameHome, screenshots: URL?, inheriting parent: [String: String]) -> [String: String] {
        let language = Bundle.preferredLocalizations(from: languages, forPreferences: Locale.preferredLanguages).first ?? "en-US"
        return parent.filter { name, _ in !owned.contains { name.hasPrefix($0) } }.merging([
            "HOME": home.url.path,
            "CFFIXED_USER_HOME": home.url.path,
            "MNG_HOME": home.shared.path,
            "TOTK_DEBUG_LOG": "1",
            "TOTK_CLOUD_SAVE_DIR": "0",
            "TOTK_SHADER_CONTRIB": home.contribution.path,
            "TOTK_LANG": language,
            "PSV_LANG": language,
        ]) { $1 }.merging(screenshots.map { ["TOTK_SCREENSHOT_DIR": $0.path] } ?? [:]) { $1 }
    }
}
#endif
