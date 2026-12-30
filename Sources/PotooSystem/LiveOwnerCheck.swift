import PotooInterface
#if canImport(LocalAuthentication)
import LocalAuthentication
#endif

public struct LiveOwnerCheck: OwnerCheck {
    public init() {}

    public func confirm(for purpose: String) async throws(Reason) {
        #if canImport(LocalAuthentication)
        nonisolated(unsafe) let context = LAContext()
        do {
            try await withTaskCancellationHandler {
                _ = try await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: purpose)
            } onCancel: {
                context.invalidate()
            }
            #if os(iOS)
            FaceID.noteChecked()
            #endif
        } catch let error as LAError {
            #if os(iOS)
            FaceID.noteChecked(error)
            #endif
            throw Self.reason(error)
        } catch {
            throw Reason(error)
        }
        #else
        throw .unsupported
        #endif
    }

    #if canImport(LocalAuthentication)
    private static func reason(_ error: LAError) -> Reason {
        switch error.code {
        case .passcodeNotSet: .devicePasscodeNeeded
        case .userCancel, .appCancel, .systemCancel, .authenticationFailed: .cancelled
        default: Reason(error)
        }
    }
    #endif
}
