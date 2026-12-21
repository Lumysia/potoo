#if os(iOS)
import Darwin
import Foundation
import os
import PotooInterface
import UIKit

struct FrameworkStarter: GameStarter {
    let endsWithEndLine = true
    /// Where each session's own copy of the game's framework goes.
    let copies: URL

    func start(_ layout: GameLayout, environment: [String: String], alive: FileHandle, overlayRequested: @escaping @Sendable () -> Void, exited: @escaping @Sendable (ExitRecord) -> Void) async throws(Reason) -> any GameControl {
        await FrameworkImages.shared.idle()
        if await FrameworkImages.shared.hasEnded {
            await MemorySettle().wait(reading: { os_proc_available_memory() })
        }
        let game = try GameFramework(try FrameworkCopy.fresh(of: layout.framework, in: copies))
        let held = FileHandle(fileDescriptor: dup(alive.fileDescriptor), closeOnDealloc: false)
        FrameworkCopy.replaceEnvironment(with: environment)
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

/// Ends games on the main thread, one at a time: a start waits until the image of the game
/// before it is dormant, since that image puts its environment back as it goes.
@MainActor final class FrameworkImages {
    static let shared = FrameworkImages()

    private var ending = false
    private(set) var hasEnded = false
    private var waiting: [CheckedContinuation<Void, Never>] = []

    func end(_ game: GameFramework) {
        guard game.canEnd else {
            game.stop()
            return
        }
        ending = true
        game.end { [self] in
            GameWindow.shared.close()
            ending = false
            hasEnded = true
            let resumed = waiting
            waiting = []
            resumed.forEach { $0.resume() }
        }
    }

    func idle() async {
        guard ending else { return }
        await withCheckedContinuation { waiting.append($0) }
    }
}

@MainActor final class FrameworkFocus: Sendable {
    private let game: GameFramework
    private var state = GameFocus()
    private var ended = false

    init(game: GameFramework) {
        self.game = game
    }

    func end() {
        guard !ended else { return }
        ended = true
        FrameworkImages.shared.end(game)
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
        let focus = focus
        Task { @MainActor in focus.end() }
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

    func bringForward() async -> Bool {
        await GameWindow.shared.bringForward()
    }

    func scanAmiibo(_ path: String) async -> AmiiboScan? {
        game.scanAmiibo(path)
    }

    func command(_ line: String) async -> String? {
        let game = game
        return await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async { continuation.resume(returning: game.command(line)) }
        }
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
    private typealias Command = @convention(c) (UnsafePointer<CChar>, UnsafeMutablePointer<CChar>, Int) -> Int32
    private typealias Handler = @convention(c) (UnsafeMutableRawPointer?) -> Void
    private typealias SetHandler = @convention(c) (Handler?, UnsafeMutableRawPointer?) -> Void

    static let apis: ClosedRange<Int32> = 1...2

    private let startCall: Start
    private let viewCall: View
    private let focusCall: Number
    private let holdCall: Number
    private let stopCall: Plain
    private let endCall: SetHandler?
    private let menuCall: SetHandler
    private let liveCall: Live?
    private let screenshotCall: Plain?
    private let amiiboCall: Scan?
    private let commandCall: Command?
    private static let longestAnswer = 1 << 18

    init(_ framework: URL) throws(Reason) {
        let binary = framework.appendingPathComponent("DmGame").path
        guard let image = dlopen(binary, RTLD_NOW | RTLD_LOCAL) else {
            throw Reason.launchFailed.with(["framework": dlerror().map { String(cString: $0) } ?? "dlopen"])
        }
        func symbol<T>(_ name: String, as type: T.Type) throws(Reason) -> T {
            guard let address = dlsym(image, name) else { throw Reason.needsNewerApp.with(["framework-symbol": name]) }
            return unsafeBitCast(address, to: type)
        }
        guard Self.apis.contains(try symbol("dm_game_api", as: Api.self)()) else { throw Reason.needsNewerApp.with(["framework": "api"]) }
        startCall = try symbol("dm_game_start", as: Start.self)
        viewCall = try symbol("dm_game_view_controller", as: View.self)
        focusCall = try symbol("dm_game_focus", as: Number.self)
        holdCall = try symbol("dm_game_hold_input", as: Number.self)
        stopCall = try symbol("dm_game_stop", as: Plain.self)
        endCall = dlsym(image, "dm_game_end").map { unsafeBitCast($0, to: SetHandler.self) }
        menuCall = try symbol("dm_game_set_menu_handler", as: SetHandler.self)
        liveCall = dlsym(image, "dm_setting_live").map { unsafeBitCast($0, to: Live.self) }
        screenshotCall = dlsym(image, "front_screenshot_take").map { unsafeBitCast($0, to: Plain.self) }
        amiiboCall = dlsym(image, "dm_amiibo_scan").map { unsafeBitCast($0, to: Scan.self) }
        commandCall = dlsym(image, "dm_control").map { unsafeBitCast($0, to: Command.self) }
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

    /// Ends the game and the process with it.
    func stop() {
        stopCall()
    }

    /// Whether the game can end and leave the process running; an older framework can't.
    var canEnd: Bool { endCall != nil }

    /// Ends the game as a quit does and leaves its image dormant; `done` runs on the main
    /// thread once it is. Should the end fail, the framework ends the process instead.
    @MainActor func end(_ done: @escaping @MainActor () -> Void) {
        guard let endCall else { return }
        let context = Unmanaged.passRetained(MainThreadCall(done)).toOpaque()
        endCall({ context in
            guard let context else { return }
            let call = Unmanaged<MainThreadCall>.fromOpaque(context).takeRetainedValue()
            MainActor.assumeIsolated { call.run() }
        }, context)
    }

    @MainActor func screenshot() -> Bool {
        guard let screenshotCall else { return false }
        screenshotCall()
        return true
    }

    /// A search of all the game's memory answers only when it is done, so this runs off the main thread.
    func command(_ line: String) -> String? {
        guard let commandCall else { return nil }
        var answer = [CChar](repeating: 0, count: Self.longestAnswer)
        _ = line.withCString { commandCall($0, &answer, answer.count) }
        return String(cString: answer)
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

private final class MainThreadCall: @unchecked Sendable {
    let run: @MainActor () -> Void

    init(_ run: @escaping @MainActor () -> Void) {
        self.run = run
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

    func bringForward() -> Bool {
        guard let window else { return false }
        window.makeKeyAndVisible()
        return true
    }

    /// Takes the ended game's window away; the app's own windows are what remains.
    func close() {
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
        observers = []
        window?.isHidden = true
        window?.rootViewController = nil
        window = nil
    }
}
#endif
