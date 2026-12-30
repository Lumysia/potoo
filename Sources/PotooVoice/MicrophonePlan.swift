/// Where a call is heard.
package enum SoundRoute: Hashable, Sendable {
    case speaker, bluetooth, wired
}

/// How the microphone opens. The route decides it, with no setting.
package struct MicrophonePlan: Hashable, Sendable {
    /// Apple's processing, which takes the speaker's sound out of the microphone. Once it is on it
    /// stays on for the call, whatever the route becomes.
    package let isProcessed: Bool
    /// The session's mode for calls, which goes with the processing.
    package var isVoiceChat: Bool { isProcessed }

    package init(route: SoundRoute, wasProcessed: Bool) {
        isProcessed = wasProcessed || route == .speaker
    }

    private init(isProcessed: Bool) { self.isProcessed = isProcessed }

    static let unprocessed = MicrophonePlan(isProcessed: false)
}
