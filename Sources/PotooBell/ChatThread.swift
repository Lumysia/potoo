import BurrowCore
import Foundation
import PotooInterface

extension Scope {
    /// The notification thread of this chat, the same whether the app or its extension posts.
    public var thread: String {
        switch self {
        case .own: "chat-saved"
        case .pair(let person): "chat-\(person)"
        case .group(let group): "group-\(group)"
        }
    }

    public var invitationThread: String { "invitations-" + thread }

    public var callThread: String { "call-" + thread }

    /// The app's link to this chat; Saved Messages has none.
    public var link: URL? {
        switch self {
        case .own: nil
        case .pair(let person): URL(string: "\(RoomPass.linkScheme)://chat/\(person)")
        case .group(let group): URL(string: "\(RoomPass.linkScheme)://group-chat/\(group)")
        }
    }
}
