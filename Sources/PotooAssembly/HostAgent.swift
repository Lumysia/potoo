#if os(macOS)
import Foundation
import PotooInterface
import PotooSystem
import ServiceManagement

struct HostAgent: BackgroundAgent {
    private static let job = "gui/\(getuid())/\(AppBundle.identifier).build-host"

    func register() throws { try LocalBuildHost.agent.register() }
    func unregister() async throws { try await LocalBuildHost.agent.unregister() }
    var needsApproval: Bool { LocalBuildHost.agent.status == .requiresApproval }
    func isRunning() async -> Bool { HostRunFile(home: LocalHostSettings.home).isHeld }
    func holdsJob() async -> Bool { await Self.launchctl("print") }
    func dropJob() async { _ = await Self.launchctl("bootout") }

    private static func launchctl(_ command: String) async -> Bool {
        let process = Process()
        process.executableURL = URL(filePath: "/bin/launchctl")
        process.arguments = [command, job]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        return await withCheckedContinuation { done in
            process.terminationHandler = { done.resume(returning: $0.terminationStatus == 0) }
            do {
                try process.run()
            } catch {
                process.terminationHandler = nil
                done.resume(returning: false)
            }
        }
    }
}
#endif
