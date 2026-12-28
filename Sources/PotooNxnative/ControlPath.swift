import PotooInterface

extension NxnativeRuntime {
    static func controlPath(of session: SessionID) -> String? {
        #if os(macOS) || os(Linux)
        ControlSocket(session: session).path
        #else
        nil
        #endif
    }
}
