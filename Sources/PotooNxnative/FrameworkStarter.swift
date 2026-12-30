#if os(iOS)
import CoreVideo
import Darwin
import Foundation
import PotooInProcess
import PotooInterface
import UIKit

struct FrameworkStarter: GameStarter {
    let runsInThisProcess = true
    let copies: URL

    func start(_ start: GameStart, overlayRequested: @escaping @Sendable () -> Void, ended: @escaping @Sendable () -> Void) async throws(Reason) -> any GameControl {
        try await FrameworkFocus.ready()
        let game = try GameFramework(try FrameworkCopy.fresh(of: start.layout.framework, in: copies))
        FrameworkCopy.replaceEnvironment(LaunchEnvironment.prefix, with: start.environment)
        let started: Result<FrameworkFocus, Reason> = await MainActor.run {
            game.onMenu(overlayRequested)
            if let failure = game.start() { return .failure(Reason.launchFailed.with(["framework": failure])) }
            guard let controller = game.viewController() else { return .failure(Reason.launchFailed.with(["framework": "no-view"])) }
            let focus = FrameworkFocus(game: game)
            focus.show(controller, leaving: start.leaving)
            return .success(focus)
        }
        return FrameworkControl(game: game, focus: try started.get())
    }
}

struct FrameworkControl: GameControl {
    let game: GameFramework
    let focus: FrameworkFocus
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

    func leaveSound(_ isLeft: Bool) async -> Bool {
        await MainActor.run { game.leaveSound(isLeft) }
    }

    func checkSharing() async throws(Reason) {
        guard game.canShare else { throw Reason.engineTooOldToShare }
    }

    func share(with tap: (any GameTap)?, at size: GamePictureSize) async throws(Reason) {
        guard await MainActor.run(body: { game.share(with: tap, at: size) }) else { throw Reason.engineTooOldToShare }
    }

    func scanAmiibo(_ path: String) async -> AmiiboScan? {
        game.scanAmiibo(path)
    }

    func command(_ line: String, patience: Duration) async -> String? { await ask(line, longest: 1 << 18) }

    func tell(_ line: String) async -> String? { await ask(line, longest: 64) }

    private func ask(_ line: String, longest: Int) async -> String? {
        let game = game
        return await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async { continuation.resume(returning: game.command(line, longest: longest)) }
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
    private typealias Picture = @convention(c) (UnsafeMutableRawPointer?, UInt64, UnsafeMutableRawPointer?) -> Void
    private typealias Sound = @convention(c) (Int32, UnsafePointer<Int16>?, UInt32, UInt32, Int32, UInt64, UnsafeMutableRawPointer?) -> Void
    private typealias Share = @convention(c) (Int32, Int32, Picture?, Sound?, UnsafeMutableRawPointer?) -> Void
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
    private let soundCall: Number?
    private let shareCall: Share?
    private let shared = SharedTap()

    init(_ framework: URL) throws(Reason) {
        let image = try LoadedFramework(framework.appendingPathComponent("DmGame"))
        guard Self.apis.contains(try image.symbol("dm_game_api", as: Api.self)()) else { throw Reason.needsNewerApp.with(["framework": "api"]) }
        startCall = try image.symbol("dm_game_start", as: Start.self)
        viewCall = try image.symbol("dm_game_view_controller", as: View.self)
        focusCall = try image.symbol("dm_game_focus", as: Number.self)
        holdCall = try image.symbol("dm_game_hold_input", as: Number.self)
        stopCall = try image.symbol("dm_game_stop", as: Plain.self)
        endCall = image.optional("dm_game_end", as: SetHandler.self)
        menuCall = try image.symbol("dm_game_set_menu_handler", as: SetHandler.self)
        liveCall = image.optional("dm_setting_live", as: Live.self)
        screenshotCall = image.optional("front_screenshot_take", as: Plain.self)
        amiiboCall = image.optional("dm_amiibo_scan", as: Scan.self)
        commandCall = image.optional("dm_control", as: Command.self)
        soundCall = image.optional("dm_game_leave_sound", as: Number.self)
        shareCall = image.optional("dm_game_share", as: Share.self)
    }

    @MainActor func start() -> String? {
        startCall().map { String(cString: $0) }
    }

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

    var canEnd: Bool { endCall != nil }

    var canShare: Bool { shareCall != nil }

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

    @MainActor func leaveSound(_ isLeft: Bool) -> Bool {
        guard let soundCall else { return false }
        soundCall(isLeft ? 1 : 0)
        return true
    }

    @MainActor func share(with tap: (any GameTap)?, at size: GamePictureSize) -> Bool {
        guard let shareCall else { return false }
        guard let tap else {
            shareCall(0, 0, nil, nil, nil)
            shared.held = nil
            return true
        }
        let held = HeldTap(tap)
        shareCall(Int32(size.side), Int32(size.framesPerSecond), { buffer, time, context in
            guard let buffer, let context else { return }
            Unmanaged<HeldTap>.fromOpaque(context).takeUnretainedValue().tap.picture(Unmanaged<CVPixelBuffer>.fromOpaque(buffer).takeUnretainedValue(), at: time)
        }, { output, samples, frames, channels, rate, time, context in
            guard let samples, let context else { return }
            let piece = GameSoundPiece(output: Int(output), samples: samples, frames: Int(frames), channels: Int(channels), rate: Int(rate), time: time)
            Unmanaged<HeldTap>.fromOpaque(context).takeUnretainedValue().tap.sound(piece)
        }, Unmanaged.passUnretained(held).toOpaque())
        shared.held = held
        return true
    }

    func command(_ line: String, longest: Int) -> String? {
        guard let commandCall else { return "err unknown\n" }
        var answer = [CChar](repeating: 0, count: longest)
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

    @MainActor func live(_ env: String, value: String?) -> Bool {
        guard let liveCall else { return false }
        return env.withCString { name in
            guard let value else { return liveCall(name, nil) }
            return value.withCString { liveCall(name, $0) }
        }
    }
}

extension GameFramework: InProcessGame {}

/// Keeps the tap the engine calls until the engine has the next one.
@MainActor
private final class SharedTap {
    var held: HeldTap?

    nonisolated init() {}
}

private final class HeldTap: Sendable {
    let tap: any GameTap

    init(_ tap: any GameTap) {
        self.tap = tap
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
#endif
