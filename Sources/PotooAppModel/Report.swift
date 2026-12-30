import BurrowCore
import Foundation
import Observation
import PotooInterface

public struct ReportedItem: Identifiable, Hashable, Sendable {
    public enum Kind: Hashable, Sendable {
        case person, message, post, comment
    }

    public let kind: Kind
    public let person: PersonRef
    public let name: String
    public let text: String
    public let date: Date?
    public let hasAttachments: Bool

    public var id: Self { self }

    public init(person: PersonRef, name: String) {
        self.init(kind: .person, person: person, name: name, text: "", date: nil, hasAttachments: false)
    }

    public init?(_ message: Message, name: String, me: PersonID) {
        guard message.sender != me, message.content != .retracted else { return nil }
        let text: String = if case .text(let text) = message.content { text } else { "" }
        self.init(kind: .message, person: PersonRef(message.sender), name: name, text: text, date: message.sentAt, hasAttachments: !message.attachments.isEmpty)
    }

    public init(_ moment: Moment, name: String) {
        self.init(kind: .post, person: PersonRef(moment.author), name: name, text: moment.text, date: moment.postedAt, hasAttachments: !moment.attachments.isEmpty)
    }

    public init(_ comment: MomentComment, name: String) {
        self.init(kind: .comment, person: PersonRef(comment.author), name: name, text: comment.text, date: comment.postedAt, hasAttachments: !comment.attachments.isEmpty)
    }

    private init(kind: Kind, person: PersonRef, name: String, text: String, date: Date?, hasAttachments: Bool) {
        self.kind = kind
        self.person = person
        self.name = name
        self.text = text
        self.date = date
        self.hasAttachments = hasAttachments
    }
}

public enum ReportReason: CaseIterable, Hashable, Sendable {
    case spam, harassment, violence, sexual, other
}

public struct ReportMail: Hashable, Sendable {
    static let longestText = 2000

    public let address: String
    public let subject: String
    public let body: String

    public init(to address: String, subject: String, lines: [String]) {
        self.address = address
        self.subject = subject
        body = lines.map { $0.count > Self.longestText ? $0.prefix(Self.longestText) + "…" : $0 }.joined(separator: "\n")
    }

    public var url: URL? {
        let plain = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        guard let to = address.addingPercentEncoding(withAllowedCharacters: plain.union(CharacterSet(charactersIn: "@"))),
              let subject = subject.addingPercentEncoding(withAllowedCharacters: plain),
              let body = body.replacing("\n", with: "\r\n").addingPercentEncoding(withAllowedCharacters: plain) else { return nil }
        return URL(string: "mailto:\(to)?subject=\(subject)&body=\(body)")
    }
}

@Observable
public final class ReportModel: BurrowActing {
    public let item: ReportedItem
    public let address: String
    public var reason: ReportReason?
    public var note = ""
    public var alsoBlocks = false
    public var failure: BurrowError?
    private let burrow: Burrow?

    init(item: ReportedItem, address: String, burrow: Burrow?) {
        self.item = item
        self.address = address
        self.burrow = burrow
    }

    public var canBlock: Bool { person.map { $0.relation != .blocked } ?? false }

    public func blockIfAsked() async -> Bool {
        guard alsoBlocks, canBlock, let burrow, let person else { return true }
        return await perform { () async throws(BurrowError) in try await burrow.friends.setBlocked(true, person.id) } != nil
    }

    private var person: Person? {
        burrow?.friends.directory.people.values.first { PersonRef($0.id) == item.person }
    }
}

extension AppModel {
    public var canReport: Bool { services.reportAddress != nil }

    public func report(on item: ReportedItem) -> ReportModel? {
        services.reportAddress.map { ReportModel(item: item, address: $0, burrow: identity.burrow) }
    }
}
