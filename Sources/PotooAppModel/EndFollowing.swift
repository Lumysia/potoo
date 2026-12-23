public struct EndFollowing: Equatable, Sendable {
    public struct Viewport: Equatable, Sendable {
        public var top: Double
        public var height: Double
        public var contentHeight: Double

        public init(top: Double, height: Double, contentHeight: Double) {
            self.top = top
            self.height = height
            self.contentHeight = contentHeight
        }

        public var reachesEnd: Bool { top + height >= contentHeight - 1 }
    }

    public private(set) var isFollowing = true

    public init() {}

    public mutating func moved(from old: Viewport, to new: Viewport) -> Bool {
        if new.reachesEnd {
            isFollowing = true
        } else if new.top < old.top {
            isFollowing = false
        }
        return isFollowing && !new.reachesEnd && new.height < old.height
    }

    public func follows(from old: ConversationRow.ID?, in rows: [ConversationRow]) -> Bool {
        guard !isFollowing else { return true }
        guard case .bubble(let last) = rows.last, last.isMine else { return false }
        return rows.dropLast().contains { $0.id == old }
    }
}
