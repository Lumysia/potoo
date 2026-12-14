import Foundation
import Observation
import PotooInterface

/// This Mac as a build host for its owner and their friends, as the switch in settings shows it.
public enum ThisMacHostState: Hashable, Sendable {
    case off
    /// Serving `folder`; `name` is the host's name once it has started and said who it is.
    case on(folder: URL, name: String?)
    /// Turned on, but the system holds the host back until the person allows it in Login Items.
    case needsApproval(folder: URL)
}

/// Runs a build host beside the app on a Mac: a background service that keeps building and
/// sending games while the app is closed, and that befriends the app's own person.
public protocol ThisMacHost: Sendable {
    func state() async -> ThisMacHostState
    /// Starts serving `folder`, the host's folder with its games and engine setup.
    func turnOn(folder: URL) async throws(Reason)
    func turnOff() async throws(Reason)
}

@Observable
public final class ThisMacHostModel {
    public private(set) var state: ThisMacHostState = .off
    public var failure: Reason?
    private let host: any ThisMacHost

    public init(host: any ThisMacHost) {
        self.host = host
    }

    public var isOn: Bool {
        if case .off = state { false } else { true }
    }

    public func reload() async {
        state = await host.state()
    }

    public func turnOn(folder: URL) async {
        failure = await attempt { try await self.host.turnOn(folder: folder) }
        await reload()
    }

    public func turnOff() async {
        failure = await attempt { try await self.host.turnOff() }
        await reload()
    }
}
