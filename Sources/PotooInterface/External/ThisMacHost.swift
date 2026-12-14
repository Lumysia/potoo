import Foundation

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
