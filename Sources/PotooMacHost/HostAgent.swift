#if os(macOS)
import Foundation
import PotooInterface
import PotooSystem
import ServiceManagement

struct HostAgent: BackgroundAgent {
    let host: LocalBuildHost

    private var job: String { "gui/\(getuid())/\(host.app.agent)" }

    func register() throws { try host.agent.register() }
    func unregister() async throws { try await host.agent.unregister() }
    var needsApproval: Bool { host.agent.status == .requiresApproval }
    func isRunning() async -> Bool { HostRunFile(home: host.app.home).isHeld }
    func holdsJob() async -> Bool { await launchctl("print") }
    func dropJob() async { _ = await launchctl("bootout") }

    private func launchctl(_ command: String) async -> Bool {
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
