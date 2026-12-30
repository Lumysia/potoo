#if os(iOS)
import CoreVideo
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
    private typealias SetLan = @convention(c) (UnsafeRawPointer?) -> Void
    private typealias Read = @convention(c) (UnsafePointer<CChar>, UnsafePointer<CChar>?, UnsafeMutablePointer<CChar>, Int32) -> Int32
    private typealias Unpack = @convention(c) (UnsafePointer<CChar>, UnsafePointer<CChar>) -> Int32
    private typealias Picture = @convention(c) (UnsafeMutableRawPointer?, UnsafeMutableRawPointer?, UInt64) -> Void
    private typealias Share = @convention(c) (Int32, Int32, Picture?, UnsafeMutableRawPointer?) -> Bool
    private typealias Plain = @convention(c) () -> Void

    private static let api: Int32 = 1

    private let startCall: Start
    private let layerCall: SetLayer
    private let resizeCall: Resize
    private let inputCall: Input
    private let audioCall: Audio
    private let pauseCall: Pause
    private let endCall: Plain
    private let lanCall: SetLan
    private let readCall: Read
    private let unpackCall: Unpack
    private let shareCall: Share?
    private let link: PSPEngineLink

    init(_ binary: URL) throws(Reason) {
        let image = try LoadedFramework(binary)
        guard try image.symbol("potoo_engine_api", as: Api.self)() == Self.api else { throw Reason.needsNewerApp.with(["framework": "api"]) }
        startCall = try image.symbol("potoo_engine_start", as: Start.self)
        layerCall = try image.symbol("potoo_engine_set_layer", as: SetLayer.self)
        resizeCall = try image.symbol("potoo_engine_resize", as: Resize.self)
        inputCall = try image.symbol("potoo_engine_input", as: Input.self)
        audioCall = try image.symbol("potoo_engine_audio", as: Audio.self)
        pauseCall = try image.symbol("potoo_engine_pause", as: Pause.self)
        lanCall = try image.symbol("potoo_engine_lan", as: SetLan.self)
        readCall = try image.symbol("potoo_engine_read", as: Read.self)
        unpackCall = try image.symbol("potoo_engine_unpack", as: Unpack.self)
        shareCall = image.optional("potoo_engine_share", as: Share.self)
        link = try PSPEngineLink(image)
        endCall = try image.symbol("potoo_engine_end", as: Plain.self)
    }

    /// `told` is called on the engine's own thread until `end` returns.
    func start(_ config: String, on layer: CAMetalLayer, lan: PSPLan?, told: @escaping @Sendable (PSPEvent, Int64, String) -> Void) -> Bool {
        layerCall(Unmanaged.passUnretained(layer).toOpaque())
        let listener = Unmanaged.passRetained(Listener(told, lan: lan))
        if lan == nil { lanCall(nil) } else { withUnsafePointer(to: PSPEngineLink.calls(listener.toOpaque())) { lanCall($0) } }
        let started = config.withCString { text in
            startCall(text, { context, event, value, text in
                guard let context, let event = PSPEvent(rawValue: event) else { return }
                let listener = Unmanaged<Listener>.fromOpaque(context)
                listener.takeUnretainedValue().told(event, value, text.map { String(cString: $0) } ?? "")
                if event == .ended { listener.release() }
            }, listener.toOpaque())
        }
        if started { lan?.attach(link) } else { listener.release() }
        return started
    }

    func resize(_ size: CGSize) { resizeCall(Int32(size.width), Int32(size.height)) }

    func press(_ buttons: PSPButtons, stick: SIMD2<Float>) { inputCall(buttons.rawValue, stick.x, stick.y) }

    func fill(_ sound: UnsafeMutablePointer<Int16>, frames: Int, rate: Double) { _ = audioCall(sound, Int32(frames), Int32(rate)) }

    func pause(_ paused: Bool) { pauseCall(paused) }

    var canShare: Bool { shareCall != nil }

    /// `shared` has to stay until the pictures are stopped with a nil `size`.
    func share(with shared: PSPShared, at size: GamePictureSize?) -> Bool {
        guard let shareCall else { return false }
        guard let size else { return shareCall(0, 0, nil, nil) }
        return shareCall(Int32(size.side), Int32(size.framesPerSecond), { context, buffer, time in
            guard let context, let buffer else { return }
            Unmanaged<PSPShared>.fromOpaque(context).takeUnretainedValue().picture(Unmanaged<CVPixelBuffer>.fromOpaque(buffer).takeUnretainedValue(), at: time)
        }, Unmanaged.passUnretained(shared).toOpaque())
    }

    /// What a file is, while no game runs.
    func read(_ file: URL, art: URL) -> Data {
        var text = [CChar](repeating: 0, count: 1 << 16)
        var length = Int(readCall(file.path, art.path, &text, Int32(text.count)))
        if length >= text.count {
            text = [CChar](repeating: 0, count: length + 1)
            length = Int(readCall(file.path, art.path, &text, Int32(text.count)))
        }
        return Data(text.prefix(max(0, length)).map { UInt8(bitPattern: $0) })
    }

    func unpack(_ file: URL, to folder: URL) -> Bool { unpackCall(file.path, folder.path) == 0 }

    /// Returns once everything is saved, stopped and freed.
    func end() { endCall() }
}

private final class Listener: Sendable {
    let told: @Sendable (PSPEvent, Int64, String) -> Void
    let lan: PSPLan?

    init(_ told: @escaping @Sendable (PSPEvent, Int64, String) -> Void, lan: PSPLan?) {
        self.told = told
        self.lan = lan
    }
}

/// The room's network, through the calls of the engine's `lan.h`.
private struct PSPEngineLink: PSPLanEngine, @unchecked Sendable {
    typealias Datagram = @convention(c) (UInt32, UInt16, UInt16, UnsafeRawPointer?, Int32) -> Void
    typealias Accept = @convention(c) (UInt32, UInt16, UInt16) -> UInt32
    typealias Receive = @convention(c) (UInt32, UnsafeRawPointer?, Int32) -> Bool
    typealias Closed = @convention(c) (UInt32) -> Void

    struct Calls {
        var context: UnsafeMutableRawPointer?
        var datagram: @convention(c) (UnsafeMutableRawPointer?, UInt16, UInt32, UInt16, UnsafeRawPointer?, Int32) -> Void
        var open: @convention(c) (UnsafeMutableRawPointer?, UInt32, UInt16, UInt32, UInt16) -> Void
        var send: @convention(c) (UnsafeMutableRawPointer?, UInt32, UnsafeRawPointer?, Int32) -> Void
        var close: @convention(c) (UnsafeMutableRawPointer?, UInt32) -> Void
    }

    private let datagramCall: Datagram
    private let acceptCall: Accept
    private let receiveCall: Receive
    private let closedCall: Closed

    init(_ image: LoadedFramework) throws(Reason) {
        datagramCall = try image.symbol("potoo_engine_lan_datagram", as: Datagram.self)
        acceptCall = try image.symbol("potoo_engine_lan_accept", as: Accept.self)
        receiveCall = try image.symbol("potoo_engine_lan_receive", as: Receive.self)
        closedCall = try image.symbol("potoo_engine_lan_closed", as: Closed.self)
    }

    static func calls(_ listener: UnsafeMutableRawPointer) -> Calls {
        Calls(
            context: listener,
            datagram: { context, port, address, to, data, count in PSPEngineLink.lan(context)?.send(from: port, to: LANEndpoint(LANAddress(address), to), PSPEngineLink.bytes(data, count)) },
            open: { context, stream, port, address, to in PSPEngineLink.lan(context)?.open(stream, from: port, to: LANEndpoint(LANAddress(address), to)) },
            send: { context, stream, data, count in PSPEngineLink.lan(context)?.send(on: stream, PSPEngineLink.bytes(data, count)) },
            close: { context, stream in PSPEngineLink.lan(context)?.send(on: stream, nil) }
        )
    }

    private static func lan(_ context: UnsafeMutableRawPointer?) -> PSPLan? {
        context.flatMap { Unmanaged<Listener>.fromOpaque($0).takeUnretainedValue().lan }
    }

    private static func bytes(_ data: UnsafeRawPointer?, _ count: Int32) -> Data {
        data.map { Data(bytes: $0, count: Int(count)) } ?? Data()
    }

    func datagram(from: LANEndpoint, to port: UInt16, _ data: Data) {
        data.withUnsafeBytes { datagramCall(from.address.value, from.port, port, $0.baseAddress, Int32($0.count)) }
    }

    func accept(from: LANEndpoint, to port: UInt16) async -> UInt32? {
        let stream = acceptCall(from.address.value, from.port, port)
        return stream == 0 ? nil : stream
    }

    func receive(_ stream: UInt32, _ data: Data) {
        let isOpen = data.withUnsafeBytes { receiveCall(stream, $0.baseAddress, Int32($0.count)) }
        if !isOpen { closedCall(stream) }
    }

    func closed(_ stream: UInt32) { closedCall(stream) }
}
#endif
