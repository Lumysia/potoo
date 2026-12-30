#if os(iOS)
import Foundation
import PotooInProcess
import PotooInterface
import QuartzCore

/// The engine's framework, through the calls of its `potoo_engine.h`. One loaded copy plays one game after another.
struct PPSSPPLibrary: @unchecked Sendable {
    private typealias Api = @convention(c) () -> Int32
    private typealias Callback = @convention(c) (UnsafeMutableRawPointer?, Int32, Int64, UnsafePointer<CChar>?) -> Void
    private typealias Start = @convention(c) (UnsafePointer<CChar>, Callback, UnsafeMutableRawPointer?) -> Bool
    private typealias SetLayer = @convention(c) (UnsafeMutableRawPointer?) -> Void
    private typealias Resize = @convention(c) (Int32, Int32) -> Void
    private typealias Input = @convention(c) (UInt32, Float, Float) -> Void
    private typealias Audio = @convention(c) (UnsafeMutablePointer<Int16>, Int32, Int32) -> Int32
    private typealias Pause = @convention(c) (Bool) -> Void
    private typealias Plain = @convention(c) () -> Void

    private static let api: Int32 = 1

    private let startCall: Start
    private let layerCall: SetLayer
    private let resizeCall: Resize
    private let inputCall: Input
    private let audioCall: Audio
    private let pauseCall: Pause
    private let endCall: Plain

    init(_ binary: URL) throws(Reason) {
        let image = try LoadedFramework(binary)
        guard try image.symbol("potoo_engine_api", as: Api.self)() == Self.api else { throw Reason.needsNewerApp.with(["framework": "api"]) }
        startCall = try image.symbol("potoo_engine_start", as: Start.self)
        layerCall = try image.symbol("potoo_engine_set_layer", as: SetLayer.self)
        resizeCall = try image.symbol("potoo_engine_resize", as: Resize.self)
        inputCall = try image.symbol("potoo_engine_input", as: Input.self)
        audioCall = try image.symbol("potoo_engine_audio", as: Audio.self)
        pauseCall = try image.symbol("potoo_engine_pause", as: Pause.self)
        endCall = try image.symbol("potoo_engine_end", as: Plain.self)
    }

    /// `told` is called on the engine's own thread until `end` returns.
    func start(_ config: String, on layer: CAMetalLayer, told: @escaping @Sendable (PSPEvent, Int64, String) -> Void) -> Bool {
        layerCall(Unmanaged.passUnretained(layer).toOpaque())
        let listener = Unmanaged.passRetained(Listener(told))
        let started = config.withCString { text in
            startCall(text, { context, event, value, text in
                guard let context, let event = PSPEvent(rawValue: event) else { return }
                let listener = Unmanaged<Listener>.fromOpaque(context)
                listener.takeUnretainedValue().told(event, value, text.map { String(cString: $0) } ?? "")
                if event == .ended { listener.release() }
            }, listener.toOpaque())
        }
        if !started { listener.release() }
        return started
    }

    func resize(_ size: CGSize) { resizeCall(Int32(size.width), Int32(size.height)) }

    func press(_ buttons: PSPButtons, stick: SIMD2<Float>) { inputCall(buttons.rawValue, stick.x, stick.y) }

    func fill(_ sound: UnsafeMutablePointer<Int16>, frames: Int, rate: Double) { _ = audioCall(sound, Int32(frames), Int32(rate)) }

    func pause(_ paused: Bool) { pauseCall(paused) }

    /// Returns once everything is saved, stopped and freed.
    func end() { endCall() }
}

private final class Listener: Sendable {
    let told: @Sendable (PSPEvent, Int64, String) -> Void

    init(_ told: @escaping @Sendable (PSPEvent, Int64, String) -> Void) {
        self.told = told
    }
}
#endif
