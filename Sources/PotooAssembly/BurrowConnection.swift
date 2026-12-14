import BurrowCore
import Foundation

nonisolated enum BurrowConnection {
    typealias Connect = @Sendable (Burrow) async throws(BurrowError) -> Void

    static func connecting(_ opened: Opened, with connect: @escaping Connect) async throws(BurrowError) -> Opened {
        switch opened {
        case .ready(let burrow):
            try await connect(burrow)
            return .ready(burrow)
        case .needsSetup(let setup):
            return .needsSetup(ConnectingSetup(setup: setup, connect: connect))
        }
    }
}

struct ConnectingSetup: Setup {
    let setup: any Setup
    let connect: BurrowConnection.Connect

    func create(_ profile: Profile, deviceName: String) async throws(BurrowError) -> NewIdentity {
        let identity = try await setup.create(profile, deviceName: deviceName)
        try await connect(identity.burrow)
        return identity
    }

    func link(deviceName: String) -> any Linking {
        ConnectingLinking(linking: setup.link(deviceName: deviceName), connect: connect)
    }

    func recover(_ phrase: RecoveryPhrase, deviceName: String) async throws(BurrowError) -> Burrow {
        let burrow = try await setup.recover(phrase, deviceName: deviceName)
        try await connect(burrow)
        return burrow
    }
}

final class ConnectingLinking: Linking {
    let steps: AsyncThrowingStream<LinkingStep, any Error>
    private let linking: any Linking

    init(linking: any Linking, connect: @escaping BurrowConnection.Connect) {
        self.linking = linking
        steps = AsyncThrowingStream { output in
            let relay = Task {
                do {
                    for try await step in linking.steps {
                        if case .ready(let burrow) = step { try await connect(burrow) }
                        output.yield(step)
                    }
                    output.finish()
                } catch {
                    output.finish(throwing: error)
                }
            }
            output.onTermination = { _ in relay.cancel() }
        }
    }

    func confirm(wordsMatch: Bool) async { await linking.confirm(wordsMatch: wordsMatch) }

    func approve(with phrase: RecoveryPhrase) async throws(BurrowError) { try await linking.approve(with: phrase) }

    func cancel() async { await linking.cancel() }
}
