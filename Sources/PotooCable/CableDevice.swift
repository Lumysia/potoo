import Foundation
import PotooInterface

/// An iPhone or iPad on this Mac's cable, seen through Potoo's app container on it. Paths are
/// relative to the container. Calls fail once the device leaves the cable.
public protocol CableDevice: Sendable {
    var name: String { get }
    func read(_ path: String) async throws(Reason) -> Data?
    func size(of path: String) async throws(Reason) -> Int64?
    func makeFolder(_ path: String) async throws(Reason)
    func write(_ data: Data, to path: String, at offset: Int64) async throws(Reason)
    func rename(_ path: String, to destination: String) async throws(Reason)
    /// Yields when the device rewrote its list, and ends when it leaves the cable.
    func changes() -> AsyncStream<Void>
}

/// The devices that come onto this Mac's cable, each yielded once per time it is plugged in.
public protocol CableDevices: Sendable {
    func attached() -> AsyncStream<any CableDevice>
}
