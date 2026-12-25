import Foundation
import Observation
import PotooInterface

@Observable
public final class RoomChatModel {
    public let room: RoomRef
    public private(set) var lines: [RoomLine] = []
    public private(set) var unread = 0
    public var draft = ""
    public var failure: Reason?

    private let services: AppServices

    init(room: RoomRef, services: AppServices) {
        self.room = room
        self.services = services
    }

    /// The newest thing someone said; who came and went doesn't count.
    public var latest: RoomLine? { lines.last(where: \.body.isSaid) }

    public var canSend: Bool { (try? RoomLine.Body.text(draft).sayable()) != nil }

    func reload() async {
        let chat = await services.rooms.chat(of: room) ?? RoomChat()
        lines = chat.lines
        unread = chat.unread
    }

    public func send() async {
        let text = draft
        draft = ""
        guard await !say(.text(text)), draft.isEmpty else { return }
        draft = text
    }

    public func send(_ phrase: RoomPhrase) async {
        _ = await say(.phrase(phrase))
    }

    public func sendAgain(_ line: RoomLine) async {
        failure = await attempt { try await self.services.rooms.sayAgain(line.id, in: self.room) }
    }

    public func markRead() async {
        await services.rooms.markChatRead(in: room)
    }

    private func say(_ body: RoomLine.Body) async -> Bool {
        failure = await attempt { try await self.services.rooms.say(body, in: self.room) }
        return failure == nil
    }
}
