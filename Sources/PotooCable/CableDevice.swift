import Foundation
import PotooInterface

public protocol CableDevice: Sendable {
    var name: String { get }
    func read(_ path: String) async throws(Reason) -> Data?
    func size(of path: String) async throws(Reason) -> Int64?
    func makeFolder(_ path: String) async throws(Reason)
    func write(_ data: Data, to path: String, at offset: Int64) async throws(Reason)
    func rename(_ path: String, to destination: String) async throws(Reason)
    func changes() -> AsyncStream<Void>
}

public protocol CableDevices: Sendable {
    func attached() -> AsyncStream<any CableDevice>
}
