#if os(iOS)
import Darwin
import Foundation
import PotooInterface
import UIKit

struct FrameworkStarter: GameStarter {
    let endsWithEndLine = true

    func start(_ layout: GameLayout, environment: [String: String], alive: FileHandle, exited: @escaping @Sendable (ExitRecord) -> Void) async throws(Reason) -> any GameControl {
        let game = try GameFramework(layout.framework)
        let held = FileHandle(fileDescriptor: dup(alive.fileDescriptor), closeOnDealloc: false)
        for (key, value) in environment { setenv(key, value, 1) }
        let started: Result<Void, Reason> = await MainActor.run {
            if let failure = game.start() { return .failure(Reason.launchFailed.with(["framework": failure])) }
            guard let controller = game.viewController() else { return .failure(Reason.launchFailed.with(["framework": "no-view"])) }
            GameWindow.shared.show(controller, focus: game.focus)
            return .success(())
        }
        try started.get()
        return FrameworkControl(game: game, held: held)
    }
}

struct FrameworkControl: GameControl {
    let game: GameFramework
    let held: FileHandle
    let processID: Int32? = nil

    func stop() {
        game.stop()
    }

    func holdInput(_ hold: Bool) {
        game.holdInput(hold)
    }

    func live(_ env: String, value: String?) async -> Bool {
        await MainActor.run { game.live(env, value: value) }
    }
}

struct GameFramework: @unchecked Sendable {
    private typealias Api = @convention(c) () -> Int32
    private typealias Start = @convention(c) () -> UnsafePointer<CChar>?
    private typealias View = @convention(c) () -> UnsafeMutableRawPointer?
    private typealias Number = @convention(c) (Int32) -> Void
    private typealias Plain = @convention(c) () -> Void
    private typealias Live = @convention(c) (UnsafePointer<CChar>, UnsafePointer<CChar>?) -> Bool

    static let api: Int32 = 1

    private let startCall: Start
    private let viewCall: View
    private let focusCall: Number
    private let holdCall: Number
    private let stopCall: Plain
    private let liveCall: Live?

    init(_ framework: URL) throws(Reason) {
        let binary = framework.appendingPathComponent("DmGame").path
        guard let image = dlopen(binary, RTLD_NOW | RTLD_LOCAL) else {
            throw Reason.launchFailed.with(["framework": dlerror().map { String(cString: $0) } ?? "dlopen"])
        }
        func symbol<T>(_ name: String, as type: T.Type) throws(Reason) -> T {
            guard let address = dlsym(image, name) else { throw Reason.needsNewerApp.with(["framework-symbol": name]) }
            return unsafeBitCast(address, to: type)
        }
        guard try symbol("dm_game_api", as: Api.self)() == Self.api else { throw Reason.needsNewerApp.with(["framework": "api"]) }
        startCall = try symbol("dm_game_start", as: Start.self)
        viewCall = try symbol("dm_game_view_controller", as: View.self)
        focusCall = try symbol("dm_game_focus", as: Number.self)
        holdCall = try symbol("dm_game_hold_input", as: Number.self)
        stopCall = try symbol("dm_game_stop", as: Plain.self)
        liveCall = dlsym(image, "dm_setting_live").map { unsafeBitCast($0, to: Live.self) }
    }

    @MainActor func start() -> String? {
        startCall().map { String(cString: $0) }
    }

    @MainActor func viewController() -> UIViewController? {
        viewCall().map { Unmanaged<UIViewController>.fromOpaque($0).takeUnretainedValue() }
    }

    func focus(_ event: Int32) {
        focusCall(event)
    }

    func holdInput(_ hold: Bool) {
        holdCall(hold ? 1 : 0)
    }

    func stop() {
        stopCall()
    }

    /// dm_setting_live touches the game's views, so it runs on the main thread; a framework without it changes nothing live.
    @MainActor func live(_ env: String, value: String?) -> Bool {
        guard let liveCall else { return false }
        return env.withCString { name in
            guard let value else { return liveCall(name, nil) }
            return value.withCString { liveCall(name, $0) }
        }
    }
}

@MainActor final class GameWindow {
    static let shared = GameWindow()

    private var window: UIWindow?
    private var observers: [NSObjectProtocol] = []

    func show(_ controller: UIViewController, focus: @escaping @Sendable (Int32) -> Void) {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        guard let scene = scenes.first(where: { $0.activationState == .foregroundActive }) ?? scenes.first else { return }
        let window = UIWindow(windowScene: scene)
        window.rootViewController = controller
        window.makeKeyAndVisible()
        self.window = window
        let center = NotificationCenter.default
        let lifecycle: [(Notification.Name, Int32)] = [
            (UIScene.willDeactivateNotification, 0),
            (UIScene.didEnterBackgroundNotification, 1),
            (UIScene.willEnterForegroundNotification, 2),
            (UIScene.didActivateNotification, 3),
        ]
        observers = lifecycle.map { name, event in
            center.addObserver(forName: name, object: scene, queue: .main) { _ in focus(event) }
        }
    }
}
#endif
