import PotooInterface

/// What a call needs of the device's sound.
package enum SoundState: Hashable, Sendable {
    /// No call.
    case off
    /// The audio session is set up. Sound runs only while it `isOn`, which the system decides on iPhone and iPad.
    case call(microphone: Bool, isOn: Bool)
}

package enum MicrophonePermission: Hashable, Sendable {
    case undetermined, denied, granted
}

/// This device's microphone and speaker. The microphone stays set up from its first use to the
/// end of the call, muted or not: Apple's voice processing gives an empty microphone when it is
/// switched off and on again.
package protocol CallSound: Sendable {
    var permission: MicrophonePermission { get }
    func askForMicrophone() async -> Bool
    func apply(_ state: SoundState) throws(Reason)
}
