import Foundation
import PotooInterface

/// System files held in memory: a file named `*.keys` is a keys file, a folder imports as
/// `version`.
public actor FakeSystemFiles: SystemFiles {
    public private(set) var current: SystemFilesState
    private let version: String

    public init(_ state: SystemFilesState = SystemFilesState(), version: String = "22.1.0") {
        current = state
        self.version = version
    }

    public func state() async -> SystemFilesState {
        current
    }

    public func importKeys(from file: URL) async throws(Reason) {
        guard file.pathExtension == "keys" else { throw .notConsoleKeys }
        current.hasKeys = true
    }

    public func removeKeys() async throws(Reason) {
        current.hasKeys = false
    }

    public func importSystemData(from folder: URL) async throws(Reason) {
        guard current.hasKeys else { throw .consoleKeysNeeded }
        current.hasSystemData = true
        current.systemVersion = version
    }

    public func removeSystemData() async throws(Reason) {
        current.hasSystemData = false
        current.systemVersion = nil
    }
}
