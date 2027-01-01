import Foundation

/// How much of an engine has arrived while `EngineBuilder.prepare` gets it.
public enum EngineFetch {
    /// Called with the bytes that arrived since the last call.
    @TaskLocal public static var report: (@Sendable (_ bytes: Int64) async -> Void)?
}
