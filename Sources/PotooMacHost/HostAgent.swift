#if os(macOS)
import Foundation
import PotooInterface
import PotooSystem
import ServiceManagement

struct HostAgent: BackgroundAgent {
    let host: LocalBuildHost

    /// The label this copy's launch agent carries, which differs from one build to the next.
    private var label: String {
        let file = Bundle.main.bundleURL.appending(path: "Contents/Library/LaunchAgents/\(host.app.agent).plist")
        let agent = (try? Data(contentsOf: file)).flatMap { try? PropertyListSerialization.propertyList(from: $0, format: nil) } as? [String: Any]
        return agent?["Label"] as? String ?? host.app.agent
    }

    func register() throws { try host.agent.register() }

    func unregister() async throws {
        await dropEarlierJobs()
        try await host.agent.unregister()
    }

    var needsApproval: Bool { host.agent.status == .requiresApproval }
    func isRunning() async -> Bool { HostRunFile(home: host.app.home).isHeld }
    func holdsJob() async -> Bool { await !jobs().isEmpty }
    func dropJob() async { await drop(jobs()) }

    /// Whether the host of another build of this app is still registered.
    func hasEarlierJob() async -> Bool { await !earlierJobs().isEmpty }

    /// The system unregisters only the label the app carries now, so an earlier one goes by hand.
    func dropEarlierJobs() async { await drop(earlierJobs()) }

    private func earlierJobs() async -> [String] {
        let label = label
        return await jobs().filter { $0 != label }
    }

    private func jobs() async -> [String] {
        await LaunchdJobs.labels(in: launchctl(["list"]), of: host.app.agent)
    }

    private func drop(_ jobs: [String]) async {
        for job in jobs { _ = await launchctl(["bootout", "gui/\(getuid())/\(job)"]) }
    }

    private func launchctl(_ arguments: [String]) async -> String {
        await withCheckedContinuation { done in
            DispatchQueue.global().async {
                let process = Process()
                let output = Pipe()
                process.executableURL = URL(filePath: "/bin/launchctl")
                process.arguments = arguments
                process.standardOutput = output
                process.standardError = FileHandle.nullDevice
                guard (try? process.run()) != nil else { return done.resume(returning: "") }
                let said = (try? output.fileHandleForReading.readToEnd()) ?? Data()
                process.waitUntilExit()
                done.resume(returning: String(decoding: said, as: UTF8.self))
            }
        }
    }
}
#endif
