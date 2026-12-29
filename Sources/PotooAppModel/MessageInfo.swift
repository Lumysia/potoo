import BurrowCore
import Foundation

public struct MessageInfo: Hashable, Sendable {
    public struct Row: Identifiable, Hashable, Sendable {
        public let person: PersonID
        public let name: PersonName
        public let known: Person?
        public let readAt: Date?
        public let sharesReceipts: Bool

        public var id: PersonID { person }
    }

    public let read: [Row]
    public let delivered: [Row]
    public let waiting: [Row]

    public var isEmpty: Bool { read.isEmpty && delivered.isEmpty && waiting.isEmpty }

    @MainActor
    public init(_ message: Message, directory: FriendDirectory) {
        self.init(message.receipts) { (directory.name(of: $0), directory.person($0)) }
    }

    public init(_ receipts: MessageReceipts, people: (PersonID) -> (PersonName, Person?)) {
        func row(_ person: PersonID) -> Row {
            let (name, known) = people(person)
            return Row(person: person, name: name, known: known, readAt: receipts.readAt[person], sharesReceipts: !receipts.unshared.contains(person))
        }
        read = receipts.read.map(row).sorted(by: Self.readOrder)
        delivered = receipts.delivered.subtracting(receipts.read).map(row).sorted(by: Self.nameOrder)
        waiting = receipts.awaited.union(receipts.unshared).subtracting(receipts.delivered).subtracting(receipts.read).map(row).sorted(by: Self.nameOrder)
    }

    private static func readOrder(_ lhs: Row, _ rhs: Row) -> Bool {
        switch (lhs.readAt, rhs.readAt) {
        case let (left?, right?) where left != right: left < right
        case (.some, nil): true
        case (nil, .some): false
        default: nameOrder(lhs, rhs)
        }
    }

    private static func nameOrder(_ lhs: Row, _ rhs: Row) -> Bool {
        let order = lhs.sortName.localizedStandardCompare(rhs.sortName)
        return order == .orderedSame ? lhs.person < rhs.person : order == .orderedAscending
    }
}

extension MessageInfo.Row {
    fileprivate var sortName: String { name.ofOther ?? "" }
}
