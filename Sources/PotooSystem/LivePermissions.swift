import Foundation
import PotooInterface
#if canImport(Network)
import Network
#endif
#if os(iOS)
import AVFoundation
import LocalAuthentication
import UIKit
#elseif os(macOS)
import AppKit
import CoreGraphics
#endif

#if canImport(Network)
extension Permission {
    public static let localNetwork = Permission(
        .localNetwork, title: "Local Network", purpose: "Friends’ devices near you, reached directly", symbol: "network",
        settings: .macPrivacy("Privacy_LocalNetwork"), isTriedOut: true,
        state: { PermissionID.localNetwork.wasAsked ? await LocalNetwork.state() : .notAsked },
        ask: { await LocalNetwork.ask() }
    )
}

/// The system doesn't say whether an app may use the local network. An app that may finds a
/// service it announces itself; one that mayn't is told so.
public enum LocalNetwork {
    static let service = "_potoo-check._tcp"
    #if os(iOS)
    private static let questionsComeInFront = true
    @MainActor private static var moves: [(Notification.Name, LocalNetworkSigns.Sign)] {
        [(UIApplication.willResignActiveNotification, .left), (UIApplication.didBecomeActiveNotification, .cameBack)]
    }
    #else
    private static let questionsComeInFront = false
    @MainActor private static var moves: [(Notification.Name, LocalNetworkSigns.Sign)] {
        [(NSApplication.didResignActiveNotification, .left), (NSApplication.didBecomeActiveNotification, .cameBack)]
    }
    #endif

    /// Notes that Potoo is about to use the network. In the background the system refuses without
    /// asking, so that isn't a time it asked.
    @MainActor
    public static func noteUse() {
        #if os(iOS)
        guard UIApplication.shared.applicationState != .background else { return }
        #endif
        PermissionID.localNetwork.noteAsked()
    }

    static func state() async -> PermissionState {
        if case .answer(let state) = await look(isAsking: false).step { state } else { .unknown }
    }

    /// A question nobody answered isn't noted, so that opening the page later doesn't bring it back.
    static func ask() async -> PermissionState {
        let (step, isRefused) = await look(isAsking: true)
        let state: PermissionState = switch step {
        case .answer(let state): state
        case .lookAgain: await Self.state()
        default: .notAsked
        }
        if [.allowed, .denied].contains(state) || (state == .unknown && isRefused) { PermissionID.localNetwork.noteAsked() }
        return state
    }

    /// Goes on when the look was called off before it came to anything.
    private static func look(isAsking: Bool) async -> (step: LocalNetworkSigns.Step, isRefused: Bool) {
        let name = UUID().uuidString, queue = DispatchQueue(label: "app.potoo.local-network")
        let (signs, sign) = AsyncStream.makeStream(of: LocalNetworkSigns.Sign.self)
        let browser = NWBrowser(for: .bonjour(type: service, domain: nil), using: .tcp)
        browser.stateUpdateHandler = { state in
            switch state {
            case .ready: sign.yield(.began)
            case .waiting(let error), .failed(let error): if isRefusal(error) { sign.yield(.refused) }
            default: break
            }
        }
        browser.browseResultsChangedHandler = { results, _ in
            let isFound = results.contains { if case .service(name, _, _, _) = $0.endpoint { true } else { false } }
            if isFound { sign.yield(.found) }
        }
        let listener = try? NWListener(using: .tcp)
        listener?.service = NWListener.Service(name: name, type: service)
        listener?.newConnectionHandler = { $0.cancel() }
        let watching = (isAsking ? await moves : []).map { name, move in
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: nil) { _ in sign.yield(move) }
        }
        browser.start(queue: queue)
        listener?.start(queue: queue)
        var timer: Task<Void, any Error>? = after(LocalNetworkSigns.patience, sign)
        defer {
            timer?.cancel()
            browser.cancel()
            listener?.cancel()
            for one in watching { NotificationCenter.default.removeObserver(one) }
        }
        var seen = LocalNetworkSigns(isAsking: isAsking, questionsComeInFront: questionsComeInFront)
        for await one in signs {
            let step = seen.take(one)
            switch step {
            case .goOn:
                continue
            case .wait(let patience):
                timer?.cancel()
                timer = patience.map { after($0, sign) }
            case .answer, .lookAgain:
                return (step, seen.isRefused)
            }
        }
        return (.goOn, seen.isRefused)
    }

    private static func after(_ patience: Duration, _ sign: AsyncStream<LocalNetworkSigns.Sign>.Continuation) -> Task<Void, any Error> {
        Task {
            try await Task.sleep(for: patience)
            sign.yield(.waited)
        }
    }

    private static func isRefusal(_ error: NWError) -> Bool {
        if case .dns(let code) = error { code == DNSServiceErrorType(kDNSServiceErr_PolicyDenied) } else { false }
    }
}
#endif

#if os(macOS)
extension Permission {
    public static let screenRecording = Permission(
        .screenRecording, title: "Screen Recording", purpose: "Show your game to the others in a call", symbol: "rectangle.dashed.badge.record",
        settings: .macPrivacy("Privacy_ScreenCapture"),
        state: { ScreenRecording.isAllowed ? .allowed : PermissionID.screenRecording.wasAsked ? .denied : .notAsked },
        request: { ScreenRecording.ask() }
    )
}

extension Identifier where Tag == PermissionTag {
    fileprivate static let screenRecording: Self = "ScreenRecording"
}

public enum ScreenRecording {
    public static var isAllowed: Bool { CGPreflightScreenCaptureAccess() }

    /// The system's question only leads to its settings, so there is no answer to wait for.
    @discardableResult
    public static func ask() -> Bool {
        PermissionID.screenRecording.noteAsked()
        return CGRequestScreenCaptureAccess()
    }
}
#endif

#if os(iOS)
extension Permission {
    public static let camera = Permission(
        "Camera", title: "Camera", purpose: "Scan the codes of friends and new devices", symbol: "camera",
        state: {
            guard AVCaptureDevice.default(for: .video) != nil else { return .unavailable }
            return switch AVCaptureDevice.authorizationStatus(for: .video) {
            case .notDetermined: .notAsked
            case .authorized: .allowed
            default: .denied
            }
        },
        request: { _ = await AVCaptureDevice.requestAccess(for: .video) }
    )

    public static let faceID = Permission(
        .faceID, title: "Face ID", purpose: "Confirm it’s you before your identity changes", symbol: "faceid",
        state: { FaceID.state() },
        request: { await FaceID.ask() }
    )
}

/// The system says when Face ID was refused, but not whether it was allowed or never asked for.
enum FaceID {
    static func state() -> PermissionState {
        let wasAsked = PermissionID.faceID.wasAsked
        let context = LAContext()
        var problem: NSError?
        let works = context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &problem)
        let isFace = context.biometryType == .faceID
        if works || problem?.code == LAError.biometryLockout.rawValue {
            return isFace ? wasAsked ? .allowed : .notAsked : .unavailable
        }
        return problem?.code == LAError.biometryNotAvailable.rawValue && (isFace || wasAsked) ? .denied : .unavailable
    }

    /// Notes the question once a check is over, unless the check was called off, maybe before
    /// anything was on screen.
    static func noteChecked(_ problem: (any Error)? = nil) {
        let calledOff: [LAError.Code] = [.appCancel, .systemCancel, .invalidContext, .notInteractive]
        if let code = (problem as? LAError)?.code, calledOff.contains(code) { return }
        if state() == .notAsked { PermissionID.faceID.noteAsked() }
    }

    static func ask() async {
        let reason = Bundle.main.object(forInfoDictionaryKey: "NSFaceIDUsageDescription") as? String
        do {
            _ = try await LAContext().evaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, localizedReason: reason ?? "Face ID")
            noteChecked()
        } catch {
            noteChecked(error)
        }
    }
}
#endif
