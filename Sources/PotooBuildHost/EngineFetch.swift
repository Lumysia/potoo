import Foundation

/// How much of an engine has arrived while `EngineBuilder.prepare` gets it.
public enum EngineFetch {
    public enum News: Sendable {
        /// This much has to be downloaded from here on; nil when nobody knows.
        case begins(Int64?)
        /// This much more of it is here, less after a transfer that broke off. `moved` of it came
        /// over the network since the last news, for the rate.
        case arrived(Int64, moved: Int64)
    }

    @TaskLocal public static var report: (@Sendable (News) async -> Void)?
}
