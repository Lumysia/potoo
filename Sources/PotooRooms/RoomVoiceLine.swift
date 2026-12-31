import BurrowCore
import Foundation

/// The voice of a room, which says so once this device left it.
struct RoomVoiceLine: VoiceLine {
    let line: any VoiceLine
    let left: @Sendable () async -> Void

    var people: AsyncStream<[VoicePerson]> { line.people }
    var packets: AsyncStream<VoicePacket> { line.packets }
    var shares: AsyncStream<[GameShare]> { line.shares }
    var endedBecause: BurrowError? { line.endedBecause }

    func send(_ frame: VoiceFrame) { line.send(frame) }

    func setMuted(_ muted: Bool) { line.setMuted(muted) }

    func share(_ details: Data) throws(BurrowError) -> any ShareLine { try line.share(details) }

    func watch(_ sharer: PeerDevice) -> any WatchedShare { line.watch(sharer) }

    func leave() async {
        await line.leave()
        await left()
    }
}
