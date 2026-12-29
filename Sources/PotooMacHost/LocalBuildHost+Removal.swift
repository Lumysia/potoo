#if os(macOS)
import BurrowCore
import Foundation
import PotooInterface
import PotooSystem
import ServiceManagement

extension LocalBuildHost {
    private static let stopping: Duration = .seconds(15)
    private static let farewell: Duration = .seconds(30)

    public func isSetUp() async -> Bool {
        HostData(of: app).exists
    }

    public func contents() async -> HostContents {
        await Task.detached(priority: .userInitiated) { [app] in HostData(of: app).contents() }.value
    }

    public func remove(builds: Bool) async throws(Reason) {
        let data = HostData(of: app)
        let host = card().flatMap { PersonID($0.person) }
        if app.settings.exists { try? app.settings.change(from: LocalHostSettings()) { $0.program = nil } }
        try await endAgent()
        let deadline = ContinuousClock.now + Self.stopping
        while data.isRunning, ContinuousClock.now < deadline { try? await Task.sleep(for: .milliseconds(200)) }
        if let burrow, let host, await MainActor.run(body: { burrow.friends.directory.person(host) }) != nil {
            try? await burrow.friends.remove(host)
        }
        await sayFarewell()
        let result = await Task.detached(priority: .userInitiated) { () -> Result<Void, Reason> in
            do throws(Reason) {
                return .success(try data.remove(builds: builds))
            } catch {
                return .failure(error)
            }
        }.value
        try result.get()
        Self.log.note("removed builds=\(builds)")
    }

    /// Runs the host's own program once more, since only it holds the host's identity.
    private func sayFarewell() async {
        let process = Process()
        process.executableURL = Bundle.main.bundleURL.appending(path: "Contents/MacOS/nx2potoo")
        process.arguments = ["leave", "--app", app.rawValue]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        let (ended, end) = AsyncStream.makeStream(of: Void.self)
        process.terminationHandler = { _ in end.finish() }
        do {
            try process.run()
        } catch {
            Self.log.problem("farewell not sent: \(error)")
            return
        }
        let limit = Task {
            try await Task.sleep(for: Self.farewell)
            process.terminate()
        }
        for await _ in ended {}
        limit.cancel()
        Self.log.note("farewell status=\(process.terminationStatus)")
    }
}
#endif
