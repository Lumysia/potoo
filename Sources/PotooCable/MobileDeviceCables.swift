#if os(macOS)
import Foundation
import PotooInterface
import Synchronization

/// iPhones and iPads on this Mac's USB cable, through the system's MobileDevice framework: when
/// one is plugged in, Potoo's app container on it over house_arrest, and its list changes over
/// notification_proxy. Devices only paired over Wi-Fi are left to Burrow.
public final class MobileDeviceCables: CableDevices {
    let log = Log("cable")

    public init() {}

    public func attached() -> AsyncStream<any CableDevice> {
        let (stream, continuation) = AsyncStream.makeStream(of: (any CableDevice).self)
        guard let api = MobileDeviceAPI.shared else {
            log.problem("phase=mobile-device reason=unavailable")
            continuation.finish()
            return stream
        }
        let watcher = AttachWatcher(api: api, found: continuation)
        watcher.start()
        continuation.onTermination = { _ in watcher.stop() }
        return stream
    }
}

extension Reason {
    /// A MobileDevice call that failed, with the framework's code under the call's name, so a log
    /// line says which call it was.
    static func mobileDevice(_ call: String, _ code: Int32) -> Reason {
        Reason.unexpected.with([call: String(code)])
    }
}

/// AFC's code for a path that isn't there.
private let afcNotFound: Int32 = 8

typealias DeviceRef = UnsafeMutableRawPointer

/// A MobileDevice or CoreFoundation reference handed between threads; MobileDevice's own
/// references are safe to use from any thread.
struct Handed<Value>: @unchecked Sendable {
    let value: Value
}

/// Follows attach and detach events on a thread of its own, since MobileDevice delivers them on
/// the run loop that subscribed.
final class AttachWatcher: Sendable {
    let api: MobileDeviceAPI
    let found: AsyncStream<any CableDevice>.Continuation
    let log = Log("cable")
    private let state = Mutex<(loop: Handed<CFRunLoop>?, devices: [String: MobileDeviceCable])>((nil, [:]))

    init(api: MobileDeviceAPI, found: AsyncStream<any CableDevice>.Continuation) {
        self.api = api
        self.found = found
    }

    func start() {
        let thread = Thread { [self] in
            var subscription: DeviceRef?
            let code = api.subscribe(attachEvent, 0, 0, Unmanaged.passUnretained(self).toOpaque(), &subscription, nil)
            guard code == 0, let subscription else {
                log.problem("phase=subscribe reason=\(Reason.mobileDevice("subscribe", code).logged)")
                found.finish()
                return
            }
            state.withLock { $0.loop = Handed(value: CFRunLoopGetCurrent()) }
            CFRunLoopRun()
            _ = api.unsubscribe(subscription)
        }
        thread.name = "cable devices"
        thread.start()
    }

    func stop() {
        let (loop, devices) = state.withLock { state in
            defer { state.devices = [:] }
            return (state.loop, state.devices)
        }
        for device in devices.values { device.left() }
        if let loop { CFRunLoopStop(loop.value) }
    }

    func event(_ device: DeviceRef, _ message: UInt32) {
        guard api.interfaceType(device) == 1 else { return }
        let id = api.identifier(device).takeRetainedValue() as String
        switch message {
        case 1:
            _ = Unmanaged<AnyObject>.fromOpaque(device).retain()
            let handed = Handed(value: device)
            DispatchQueue.global().async { [self] in
                let device = handed.value
                do throws(Reason) {
                    let cable = try MobileDeviceCable(api: api, device: device, id: id)
                    let replaced = state.withLock { $0.devices.updateValue(cable, forKey: id) }
                    replaced?.left()
                    found.yield(cable)
                } catch {
                    log.problem("device=\(id) phase=open reason=\(error.logged)")
                    Unmanaged<AnyObject>.fromOpaque(device).release()
                }
            }
        case 2:
            state.withLock { $0.devices.removeValue(forKey: id) }?.left()
        default:
            break
        }
    }
}

private let attachEvent: MobileDeviceAPI.Callback = { info, context in
    guard let context else { return }
    let watcher = Unmanaged<AttachWatcher>.fromOpaque(context).takeUnretainedValue()
    watcher.event(info.load(as: DeviceRef.self), info.load(fromByteOffset: 8, as: UInt32.self))
}

/// One device on the cable. MobileDevice calls block, so each runs on the device's own queue,
/// which is also the only place its connection pointers are used.
final class MobileDeviceCable: CableDevice, @unchecked Sendable {
    let name: String
    private let api: MobileDeviceAPI
    private let device: DeviceRef
    private let afc: DeviceRef
    private let notifications: DeviceRef?
    private let queue: DispatchQueue
    private let open = Mutex<(path: String, ref: UInt64, position: Int64)?>(nil)
    private let stream = AsyncStream.makeStream(of: Void.self)
    private let gone = Mutex(false)

    init(api: MobileDeviceAPI, device: DeviceRef, id: String) throws(Reason) {
        self.api = api
        self.device = device
        name = id
        queue = DispatchQueue(label: "cable \(id)")
        try Self.check(api.connect(device), "connect")
        try Self.check(api.validatePairing(device), "validate-pairing")
        try Self.check(api.startSession(device), "start-session")
        defer { _ = api.stopSession(device) }
        var afc: DeviceRef?
        try Self.check(api.houseArrest(device, CableWantList.appBundle as CFString, nil, &afc), "house-arrest")
        guard let afc else { throw .mobileDevice("house-arrest", -1) }
        self.afc = afc
        var notifications: DeviceRef?
        if api.startService(device, "com.apple.mobile.notification_proxy" as CFString, nil, &notifications) != 0 {
            notifications = nil
        }
        self.notifications = notifications
        listen()
    }

    func changes() -> AsyncStream<Void> { stream.stream }

    func left() {
        guard !gone.withLock({ gone in defer { gone = true }; return gone }) else { return }
        stream.continuation.finish()
        queue.async { [self] in
            if let notifications { api.invalidate(notifications) }
            if let handle = open.withLock({ $0 }) { _ = api.fileClose(afc, handle.ref) }
            _ = api.afcClose(afc)
            _ = api.disconnect(device)
            Unmanaged<AnyObject>.fromOpaque(device).release()
        }
    }

    private func listen() {
        guard let notifications else { return }
        let api = api
        let observe = ["Command": "ObserveNotification", "Name": CableWantList.changed] as CFDictionary
        guard api.send(notifications, observe, CFPropertyListFormat.binaryFormat_v1_0.rawValue) == 0 else { return }
        let thread = Thread { [self] in
            while true {
                var message: Unmanaged<CFPropertyList>?
                var format: Int = 0
                guard api.receive(notifications, &message, &format) == 0, let message else { break }
                let reply = message.takeRetainedValue() as? [String: Any]
                if reply?["Command"] as? String == "RelayNotification", reply?["Name"] as? String == CableWantList.changed {
                    stream.continuation.yield()
                }
            }
        }
        thread.name = "cable \(name) notifications"
        thread.start()
    }

    func read(_ path: String) async throws(Reason) -> Data? {
        try await run { () throws(Reason) -> Data? in
            var ref: UInt64 = 0
            let opened = self.api.fileOpen(self.afc, path, 1, &ref)
            guard opened != afcNotFound else { return nil }
            try Self.check(opened, "open")
            defer { _ = self.api.fileClose(self.afc, ref) }
            var data = Data()
            var buffer = [UInt8](repeating: 0, count: 1 << 20)
            while true {
                var count = buffer.count
                try Self.check(buffer.withUnsafeMutableBytes { self.api.fileRead(self.afc, ref, $0.baseAddress!, &count) }, "read")
                guard count > 0 else { return data }
                data.append(contentsOf: buffer[..<min(count, buffer.count)])
            }
        }
    }

    func size(of path: String) async throws(Reason) -> Int64? {
        try await run { () throws(Reason) -> Int64? in
            var info: DeviceRef?
            guard self.api.fileInfoOpen(self.afc, path, &info) == 0, let info else { return nil }
            defer { _ = self.api.keyValueClose(info) }
            var key: UnsafeMutablePointer<CChar>?
            var value: UnsafeMutablePointer<CChar>?
            while self.api.keyValueRead(info, &key, &value) == 0, let key, let value {
                if String(cString: key) == "st_size" { return Int64(String(cString: value)) }
            }
            return nil
        }
    }

    func makeFolder(_ path: String) async throws(Reason) {
        try await run { () throws(Reason) in
            _ = self.api.directoryCreate(self.afc, path)
        }
    }

    func write(_ data: Data, to path: String, at offset: Int64) async throws(Reason) {
        try await run { () throws(Reason) in
            var handle = self.open.withLock { $0 }
            if handle?.path != path {
                if let handle { _ = self.api.fileClose(self.afc, handle.ref) }
                var ref: UInt64 = 0
                try Self.check(self.api.fileOpen(self.afc, path, 2, &ref), "open")
                handle = (path, ref, -1)
            }
            guard var current = handle else { return }
            self.open.withLock { $0 = current }
            if current.position != offset {
                try Self.check(self.api.fileSeek(self.afc, current.ref, offset, 0), "seek")
            }
            try Self.check(data.withUnsafeBytes { self.api.fileWrite(self.afc, current.ref, $0.baseAddress!, $0.count) }, "write")
            current.position = offset + Int64(data.count)
            self.open.withLock { $0 = current }
        }
    }

    func rename(_ path: String, to destination: String) async throws(Reason) {
        try await run { () throws(Reason) in
            if let handle = self.open.withLock({ $0 }), handle.path == path {
                _ = self.api.fileClose(self.afc, handle.ref)
                self.open.withLock { $0 = nil }
            }
            try Self.check(self.api.renamePath(self.afc, path, destination), "rename")
        }
    }

    private func run<Value: Sendable>(_ body: @escaping @Sendable () throws(Reason) -> Value) async throws(Reason) -> Value {
        let result = await withCheckedContinuation { continuation in
            queue.async { [self] in
                guard !gone.withLock({ $0 }) else {
                    continuation.resume(returning: Result<Value, Reason>.failure(.offline))
                    return
                }
                continuation.resume(returning: Result { () throws(Reason) -> Value in try body() })
            }
        }
        return try result.get()
    }

    private static func check(_ code: Int32, _ call: String) throws(Reason) {
        guard code == 0 else { throw .mobileDevice(call, code) }
    }
}

/// The MobileDevice calls the cable uses, looked up once from the private framework every Mac has.
/// Nothing checks these signatures, so each follows the framework's 64-bit ABI as tools that
/// use it declare it: AFC lengths are `size_t`, file refs and open modes 64-bit.
struct MobileDeviceAPI: @unchecked Sendable {
    typealias Callback = @convention(c) (UnsafeRawPointer, UnsafeMutableRawPointer?) -> Void

    static let shared = MobileDeviceAPI()

    let subscribe: @convention(c) (Callback, UInt32, UInt32, UnsafeMutableRawPointer?, UnsafeMutablePointer<DeviceRef?>, CFDictionary?) -> Int32
    let unsubscribe: @convention(c) (DeviceRef) -> Int32
    let identifier: @convention(c) (DeviceRef) -> Unmanaged<CFString>
    let interfaceType: @convention(c) (DeviceRef) -> Int32
    let connect: @convention(c) (DeviceRef) -> Int32
    let disconnect: @convention(c) (DeviceRef) -> Int32
    let validatePairing: @convention(c) (DeviceRef) -> Int32
    let startSession: @convention(c) (DeviceRef) -> Int32
    let stopSession: @convention(c) (DeviceRef) -> Int32
    let houseArrest: @convention(c) (DeviceRef, CFString, CFDictionary?, UnsafeMutablePointer<DeviceRef?>) -> Int32
    let startService: @convention(c) (DeviceRef, CFString, CFDictionary?, UnsafeMutablePointer<DeviceRef?>) -> Int32
    let send: @convention(c) (DeviceRef, CFPropertyList, Int) -> Int32
    let receive: @convention(c) (DeviceRef, UnsafeMutablePointer<Unmanaged<CFPropertyList>?>, UnsafeMutablePointer<Int>) -> Int32
    let invalidate: @convention(c) (DeviceRef) -> Void
    let afcClose: @convention(c) (DeviceRef) -> Int32
    let fileOpen: @convention(c) (DeviceRef, UnsafePointer<CChar>, UInt64, UnsafeMutablePointer<UInt64>) -> Int32
    let fileRead: @convention(c) (DeviceRef, UInt64, UnsafeMutableRawPointer, UnsafeMutablePointer<Int>) -> Int32
    let fileWrite: @convention(c) (DeviceRef, UInt64, UnsafeRawPointer, Int) -> Int32
    let fileSeek: @convention(c) (DeviceRef, UInt64, Int64, UInt64) -> Int32
    let fileClose: @convention(c) (DeviceRef, UInt64) -> Int32
    let fileInfoOpen: @convention(c) (DeviceRef, UnsafePointer<CChar>, UnsafeMutablePointer<DeviceRef?>) -> Int32
    let keyValueRead: @convention(c) (DeviceRef, UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>, UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>) -> Int32
    let keyValueClose: @convention(c) (DeviceRef) -> Int32
    let directoryCreate: @convention(c) (DeviceRef, UnsafePointer<CChar>) -> Int32
    let renamePath: @convention(c) (DeviceRef, UnsafePointer<CChar>, UnsafePointer<CChar>) -> Int32

    private init?() {
        guard let library = dlopen("/System/Library/PrivateFrameworks/MobileDevice.framework/MobileDevice", RTLD_NOW) else { return nil }
        func load<T>(_ name: String) -> T? {
            dlsym(library, name).map { unsafeBitCast($0, to: T.self) }
        }
        guard let subscribe: @convention(c) (Callback, UInt32, UInt32, UnsafeMutableRawPointer?, UnsafeMutablePointer<DeviceRef?>, CFDictionary?) -> Int32 = load("AMDeviceNotificationSubscribeWithOptions"),
              let unsubscribe: @convention(c) (DeviceRef) -> Int32 = load("AMDeviceNotificationUnsubscribe"),
              let identifier: @convention(c) (DeviceRef) -> Unmanaged<CFString> = load("AMDeviceCopyDeviceIdentifier"),
              let interfaceType: @convention(c) (DeviceRef) -> Int32 = load("AMDeviceGetInterfaceType"),
              let connect: @convention(c) (DeviceRef) -> Int32 = load("AMDeviceConnect"),
              let disconnect: @convention(c) (DeviceRef) -> Int32 = load("AMDeviceDisconnect"),
              let validatePairing: @convention(c) (DeviceRef) -> Int32 = load("AMDeviceValidatePairing"),
              let startSession: @convention(c) (DeviceRef) -> Int32 = load("AMDeviceStartSession"),
              let stopSession: @convention(c) (DeviceRef) -> Int32 = load("AMDeviceStopSession"),
              let houseArrest: @convention(c) (DeviceRef, CFString, CFDictionary?, UnsafeMutablePointer<DeviceRef?>) -> Int32 = load("AMDeviceCreateHouseArrestService"),
              let startService: @convention(c) (DeviceRef, CFString, CFDictionary?, UnsafeMutablePointer<DeviceRef?>) -> Int32 = load("AMDeviceSecureStartService"),
              let send: @convention(c) (DeviceRef, CFPropertyList, Int) -> Int32 = load("AMDServiceConnectionSendMessage"),
              let receive: @convention(c) (DeviceRef, UnsafeMutablePointer<Unmanaged<CFPropertyList>?>, UnsafeMutablePointer<Int>) -> Int32 = load("AMDServiceConnectionReceiveMessage"),
              let invalidate: @convention(c) (DeviceRef) -> Void = load("AMDServiceConnectionInvalidate"),
              let afcClose: @convention(c) (DeviceRef) -> Int32 = load("AFCConnectionClose"),
              let fileOpen: @convention(c) (DeviceRef, UnsafePointer<CChar>, UInt64, UnsafeMutablePointer<UInt64>) -> Int32 = load("AFCFileRefOpen"),
              let fileRead: @convention(c) (DeviceRef, UInt64, UnsafeMutableRawPointer, UnsafeMutablePointer<Int>) -> Int32 = load("AFCFileRefRead"),
              let fileWrite: @convention(c) (DeviceRef, UInt64, UnsafeRawPointer, Int) -> Int32 = load("AFCFileRefWrite"),
              let fileSeek: @convention(c) (DeviceRef, UInt64, Int64, UInt64) -> Int32 = load("AFCFileRefSeek"),
              let fileClose: @convention(c) (DeviceRef, UInt64) -> Int32 = load("AFCFileRefClose"),
              let fileInfoOpen: @convention(c) (DeviceRef, UnsafePointer<CChar>, UnsafeMutablePointer<DeviceRef?>) -> Int32 = load("AFCFileInfoOpen"),
              let keyValueRead: @convention(c) (DeviceRef, UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>, UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>) -> Int32 = load("AFCKeyValueRead"),
              let keyValueClose: @convention(c) (DeviceRef) -> Int32 = load("AFCKeyValueClose"),
              let directoryCreate: @convention(c) (DeviceRef, UnsafePointer<CChar>) -> Int32 = load("AFCDirectoryCreate"),
              let renamePath: @convention(c) (DeviceRef, UnsafePointer<CChar>, UnsafePointer<CChar>) -> Int32 = load("AFCRenamePath")
        else { return nil }
        self.subscribe = subscribe
        self.unsubscribe = unsubscribe
        self.identifier = identifier
        self.interfaceType = interfaceType
        self.connect = connect
        self.disconnect = disconnect
        self.validatePairing = validatePairing
        self.startSession = startSession
        self.stopSession = stopSession
        self.houseArrest = houseArrest
        self.startService = startService
        self.send = send
        self.receive = receive
        self.invalidate = invalidate
        self.afcClose = afcClose
        self.fileOpen = fileOpen
        self.fileRead = fileRead
        self.fileWrite = fileWrite
        self.fileSeek = fileSeek
        self.fileClose = fileClose
        self.fileInfoOpen = fileInfoOpen
        self.keyValueRead = keyValueRead
        self.keyValueClose = keyValueClose
        self.directoryCreate = directoryCreate
        self.renamePath = renamePath
    }
}
#endif
