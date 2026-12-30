import BurrowCore
import Foundation

/// What a message still waits for, and so what moves it on.
public enum MessageWait: Hashable, Sendable {
    case internet
    case person(PersonName)
    case group
    /// Everyone needed is online, and it still hasn't gone through.
    case nextTry
}

public enum ShownStatus: Hashable, Sendable {
    case sending
    case unsent(MessageWait)
    /// Someone else keeps it and passes it on.
    case held(MessageWait)
    case delivered
    case read
    case readBy(Int)
    case readByEveryone

    /// How long a message may take before its status says why it is still here.
    public static let patience: TimeInterval = 10

    @MainActor
    public init?(_ message: Message, directory: FriendDirectory, isOffline: Bool = false, now: Date = .now) {
        guard let status = message.status else { return nil }
        switch status {
        case .sending, .held(.ownDevice):
            if isOffline {
                self = .unsent(.internet)
            } else if now.timeIntervalSince(message.sentAt) < Self.patience {
                self = .sending
            } else {
                self = .unsent(MessageWait(for: message, directory: directory))
            }
        case .held: self = .held(MessageWait(for: message, directory: directory))
        case .delivered: self = .delivered
        case .read:
            guard case .group = message.id.scope else {
                self = .read
                return
            }
            self = message.receipts.isReadByAll ? .readByEveryone : .readBy(message.receipts.read.count)
        }
    }

    /// Whether checking the network can say why `message` is still here.
    @MainActor
    public static func isWorthChecking(_ message: Message?, directory: FriendDirectory, isOffline: Bool) -> Bool {
        guard !isOffline, let message else { return false }
        return ShownStatus(message, directory: directory)?.isWaiting == true
    }

    var isWaiting: Bool {
        switch self {
        case .sending, .unsent, .held: true
        case .delivered, .read, .readBy, .readByEveryone: false
        }
    }
}

extension MessageWait {
    @MainActor
    fileprivate init(for message: Message, directory: FriendDirectory) {
        switch message.id.scope {
        case .own: self = .nextTry
        case .pair(let person):
            self = directory.person(person)?.presence.isOnline == true ? .nextTry : .person(directory.name(of: person))
        case .group:
            let isAnyoneOnline = message.receipts.awaited.union(message.receipts.unshared).contains { directory.person($0)?.presence.isOnline == true }
            self = isAnyoneOnline ? .nextTry : .group
        }
    }
}

extension NetworkReport {
    /// The device has a network, but nothing Potoo needs answers through it.
    public var isBlocked: Bool {
        !servers.isEmpty && !servers.contains(where: \.isAnswering) && (dhtNodes ?? 0) == 0
    }
}
