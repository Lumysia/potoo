import PotooInterface

extension NxnativeRuntime {
    /// Where a game in its own process takes command lines; nil where the game is in this process.
    static func controlPath(of session: SessionID) -> String? {
        #if os(macOS) || os(Linux)
        ControlSocket(session: session).path
        #else
        nil
        #endif
    }

    static func controlSocket(of session: SessionID) -> (@Sendable (String, Duration) async -> String?)? {
        #if os(macOS) || os(Linux)
        let socket = ControlSocket(session: session)
        return { await socket.ask($0, patience: $1) }
        #else
        nil
        #endif
    }
}
