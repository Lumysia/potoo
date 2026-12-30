import PotooInterface

/// What a call needs of the device's sound.
package enum SoundState: Hashable, Sendable {
    /// No call.
    case off
    /// The audio session is set up. Sound runs only while it `isOn`, which the system decides on iPhone and iPad.
    case call(microphone: Bool, isOn: Bool)
    /// A room's voice, which the system knows nothing of: the audio session is set up and switched on.
    case room(microphone: Bool)
    /// The microphone without Apple's processing wherever it sounds, which a sound test compares with.
    case unprocessed

    var isSwitchedBySystem: Bool {
        switch self {
        case .off, .call: true
        case .room, .unprocessed: false
        }
    }

    var parts: (microphone: Bool, isOn: Bool)? {
        switch self {
        case .off: nil
        case .call(let microphone, let isOn): (microphone, isOn)
        case .room(let microphone): (microphone, true)
        case .unprocessed: (true, true)
        }
    }
}

package enum MicrophonePermission: Hashable, Sendable {
    case undetermined, denied, granted
}

/// This device's microphone and speaker. The microphone stays set up from its first use to the
/// end of the call, muted or not: Apple's voice processing gives an empty microphone when it is
/// switched off and on again.
package protocol CallSound: Sendable {
    var permission: MicrophonePermission { get }
    var route: SoundRoute { get }
    /// The route now, and after every change of the devices.
    var routes: AsyncStream<SoundRoute> { get }
    func askForMicrophone() async -> Bool
    func apply(_ state: SoundState) throws(Reason)
}
