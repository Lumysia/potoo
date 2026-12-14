#if os(iOS)
import Darwin
import Foundation
import PotooInterface
import UIKit

struct FrameworkStarter: GameStarter {
    let endsWithEndLine = true

    func start(_ layout: GameLayout, environment: [String: String], alive: FileHandle, overlayRequested: @escaping @Sendable () -> Void, exited: @escaping @Sendable (ExitRecord) -> Void) async throws(Reason) -> any GameControl {
        let game = try GameFramework(layout.framework)
        let held = FileHandle(fileDescriptor: dup(alive.fileDescriptor), closeOnDealloc: false)
        for (key, value) in environment { setenv(key, value, 1) }
        let started: Result<FrameworkFocus, Reason> = await MainActor.run {
            game.onMenu(overlayRequested)
            if let failure = game.start() { return .failure(Reason.launchFailed.with(["framework": failure])) }
            guard let controller = game.viewController() else { return .failure(Reason.launchFailed.with(["framework": "no-view"])) }
            let focus = FrameworkFocus(game: game)
            GameWindow.shared.show(controller) { event in focus.scene(event) }
            return .success(focus)
        }
        return FrameworkControl(game: game, focus: try started.get(), held: held)
    }
}

@MainActor final class FrameworkFocus: Sendable {
    private let game: GameFramework
    private var state = GameFocus()

    init(game: GameFramework) {
        self.game = game
    }

    func scene(_ event: GameFocus.Event) {
        state.scene(event).forEach(game.focus)
    }

    func overlay(_ overlay: OverlayState) {
        switch overlay {
        case .shown(let suspendsGame):
            game.holdInput(true)
            state.suspend(suspendsGame).forEach(game.focus)
        case .hidden:
            state.suspend(false).forEach(game.focus)
            game.holdInput(false)
        }
    }
}

struct FrameworkControl: GameControl {
    let game: GameFramework
    let focus: FrameworkFocus
    let held: FileHandle
    let processID: Int32? = nil

    func stop() {
        game.stop()
    }

    func overlay(_ state: OverlayState) async {
        await focus.overlay(state)
    }

    func live(_ env: String, value: String?) async -> Bool {
        await MainActor.run { game.live(env, value: value) }
    }

    func screenshot() async -> Bool {
        await MainActor.run { game.screenshot() }
    }

    func scanAmiibo(_ path: String) async -> AmiiboScan? {
        game.scanAmiibo(path)
    }
}

struct GameFramework: @unchecked Sendable {
    private typealias Api = @convention(c) () -> Int32
    private typealias Start = @convention(c) () -> UnsafePointer<CChar>?
    private typealias View = @convention(c) () -> UnsafeMutableRawPointer?
    private typealias Number = @convention(c) (Int32) -> Void
    private typealias Plain = @convention(c) () -> Void
    private typealias Live = @convention(c) (UnsafePointer<CChar>, UnsafePointer<CChar>?) -> Bool
    private typealias Scan = @convention(c) (UnsafePointer<CChar>) -> Int32
    private typealias Handler = @convention(c) (UnsafeMutableRawPointer?) -> Void
    private typealias SetHandler = @convention(c) (Handler?, UnsafeMutableRawPointer?) -> Void

    static let api: Int32 = 1

    private let startCall: Start
    private let viewCall: View
    private let focusCall: Number
    private let holdCall: Number
    private let stopCall: Plain
    private let menuCall: SetHandler
    private let liveCall: Live?
    private let screenshotCall: Plain?
    private let amiiboCall: Scan?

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
        menuCall = try symbol("dm_game_set_menu_handler", as: SetHandler.self)
        liveCall = dlsym(image, "dm_setting_live").map { unsafeBitCast($0, to: Live.self) }
        screenshotCall = dlsym(image, "front_screenshot_take").map { unsafeBitCast($0, to: Plain.self) }
        amiiboCall = dlsym(image, "dm_amiibo_scan").map { unsafeBitCast($0, to: Scan.self) }
    }

    @MainActor func start() -> String? {
        startCall().map { String(cString: $0) }
    }

    /// The touch controls' menu button runs `opened`; the framework keeps it for the life of the process, which ends with the game.
    @MainActor func onMenu(_ opened: @escaping @Sendable () -> Void) {
        let context = Unmanaged.passRetained(MenuOpened(opened)).toOpaque()
        menuCall({ context in
            guard let context else { return }
            Unmanaged<MenuOpened>.fromOpaque(context).takeUnretainedValue().run()
        }, context)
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

    @MainActor func screenshot() -> Bool {
        guard let screenshotCall else { return false }
        screenshotCall()
        return true
    }

    func scanAmiibo(_ path: String) -> AmiiboScan? {
        guard let amiiboCall else { return nil }
        return switch path.withCString(amiiboCall) {
        case 1: .placed
        case -1: .readerBusy
        default: .notADump
        }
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

private final class MenuOpened: Sendable {
    let run: @Sendable () -> Void

    init(_ run: @escaping @Sendable () -> Void) {
        self.run = run
    }
}

@MainActor final class GameWindow {
    static let shared = GameWindow()

    private var window: UIWindow?
    private var observers: [NSObjectProtocol] = []

    func show(_ controller: UIViewController, focus: @escaping @MainActor (GameFocus.Event) -> Void) {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        guard let scene = scenes.first(where: { $0.activationState == .foregroundActive }) ?? scenes.first else { return }
        let window = UIWindow(windowScene: scene)
        window.rootViewController = controller
        window.makeKeyAndVisible()
        self.window = window
        let center = NotificationCenter.default
        let lifecycle: [(Notification.Name, GameFocus.Event)] = [
            (UIScene.willDeactivateNotification, 0),
            (UIScene.didEnterBackgroundNotification, 1),
            (UIScene.willEnterForegroundNotification, 2),
            (UIScene.didActivateNotification, 3),
        ]
        observers = lifecycle.map { name, event in
            center.addObserver(forName: name, object: scene, queue: .main) { _ in MainActor.assumeIsolated { focus(event) } }
        }
    }
}
#endif
