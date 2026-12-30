#if os(macOS)
import CoreAudio

/// Where the Mac plays its sound. Everything here runs on the queue it was given.
final class MacSpeakers: @unchecked Sendable {
    private static let system = AudioObjectID(kAudioObjectSystemObject)
    private static let headphones: UInt32 = 0x6864_706E

    private var watched: Set<AudioObjectID> = []

    var route: SoundRoute {
        guard let device = Self.output else { return .speaker }
        switch Self.transport(of: device) {
        case kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE: return .bluetooth
        case kAudioDeviceTransportTypeUSB: return .wired
        default: return Self.number(kAudioDevicePropertyDataSource, of: device, in: kAudioObjectPropertyScopeOutput) == Self.headphones ? .wired : .speaker
        }
    }

    static var builtInMicrophone: AudioDeviceID? {
        devices.first { transport(of: $0) == kAudioDeviceTransportTypeBuiltIn && size(kAudioDevicePropertyStreams, of: $0, in: kAudioObjectPropertyScopeInput) > 0 }
    }

    func watch(on queue: DispatchQueue, _ changed: @escaping @Sendable () -> Void) {
        var address = Self.address(kAudioHardwarePropertyDefaultOutputDevice)
        AudioObjectAddPropertyListenerBlock(Self.system, &address, queue) { [weak self] _, _ in
            self?.watchJack(on: queue, changed)
            changed()
        }
        queue.async { self.watchJack(on: queue, changed) }
    }

    private func watchJack(on queue: DispatchQueue, _ changed: @escaping @Sendable () -> Void) {
        guard let device = Self.output, watched.insert(device).inserted else { return }
        var address = Self.address(kAudioDevicePropertyDataSource, in: kAudioObjectPropertyScopeOutput)
        AudioObjectAddPropertyListenerBlock(device, &address, queue) { _, _ in changed() }
    }

    private static var output: AudioDeviceID? {
        number(kAudioHardwarePropertyDefaultOutputDevice, of: system).flatMap { $0 == kAudioObjectUnknown ? nil : $0 }
    }

    private static var devices: [AudioDeviceID] {
        var address = address(kAudioHardwarePropertyDevices)
        var size = size(kAudioHardwarePropertyDevices, of: system)
        var found = [AudioDeviceID](repeating: kAudioObjectUnknown, count: Int(size) / MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(system, &address, 0, nil, &size, &found) == noErr else { return [] }
        return found
    }

    private static func transport(of device: AudioDeviceID) -> UInt32? { number(kAudioDevicePropertyTransportType, of: device) }

    private static func number(_ property: AudioObjectPropertySelector, of object: AudioObjectID, in scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> UInt32? {
        var address = address(property, in: scope)
        var value: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        return AudioObjectGetPropertyData(object, &address, 0, nil, &size, &value) == noErr ? value : nil
    }

    private static func size(_ property: AudioObjectPropertySelector, of object: AudioObjectID, in scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> UInt32 {
        var address = address(property, in: scope)
        var size: UInt32 = 0
        return AudioObjectGetPropertyDataSize(object, &address, 0, nil, &size) == noErr ? size : 0
    }

    private static func address(_ property: AudioObjectPropertySelector, in scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: property, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }
}
#endif
