import Foundation
import PotooInterface

/// How a program is started.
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

package struct SessionPace: Codable, Hashable, Sendable {
    package var look: Duration = .seconds(1)
    package var quiet: TimeInterval = 3
    package var beat: TimeInterval = 60
    package var assumedShown: TimeInterval = 180

    package init() {}

    package init(look: Duration, quiet: TimeInterval, beat: TimeInterval, assumedShown: TimeInterval) {
        self.look = look
        self.quiet = quiet
        self.beat = beat
        self.assumedShown = assumedShown
    }
}

/// Which of a session's saves go to the cloud, and where their history goes on from.
package struct SessionSends: Codable, Hashable, Sendable {
    package var cloud: SaveCloudPlace
    package var parts: Set<SavePart>
    package var history: SaveHistoryStart?
}

/// What a keeper needs besides the session's folder. It holds the game's whole environment, so the keeper deletes it as soon as it has read it.
package struct SessionJob: Codable, Sendable {
    package var launch: GameLaunch
    package var sends: SessionSends?
    package var pace: SessionPace

    package init(launch: GameLaunch, sends: SessionSends?, pace: SessionPace) {
        self.launch = launch
        self.sends = sends
        self.pace = pace
    }
}

extension SessionFolder {
    private var job: URL { url.appendingPathComponent("job.json") }

    package func write(_ job: SessionJob) throws(Reason) {
        do {
            let data = try JSONEncoder().encode(job)
            guard FileManager.default.createFile(atPath: self.job.path, contents: data, attributes: [.posixPermissions: 0o600]) else { throw CocoaError(.fileWriteUnknown) }
        } catch {
            throw Reason(error)
        }
    }

    package func takeJob() throws(Reason) -> SessionJob {
        do {
            let data = try Data(contentsOf: job)
            try FileManager.default.removeItem(at: job)
            return try JSONDecoder().decode(SessionJob.self, from: data)
        } catch {
            throw Reason(error)
        }
    }

    /// Notes again and again that the game is still there, until cancelled.
    package func beating(every interval: TimeInterval) -> Task<Void, Never> {
        Task {
            while !Task.isCancelled {
                beat(Date())
                try? await Task.sleep(for: .seconds(interval))
            }
        }
    }
}
