/// Whether a chat keeps its newest message in view: from the start and whenever its end is
/// reached, until the reader scrolls up. A message that arrives or a keyboard that comes up
/// moves the end away without the reader leaving it.
public struct EndFollowing: Equatable, Sendable {
    /// The part of the messages in view, in points from their top.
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

    /// Takes in how the view moved, and says whether it has to scroll to keep the end in view.
    public mutating func moved(from old: Viewport, to new: Viewport) -> Bool {
        if new.reachesEnd {
            isFollowing = true
        } else if new.top < old.top {
            isFollowing = false
        }
        return isFollowing && !new.reachesEnd && new.height < old.height
    }

    /// Whether the end moves into view for a change of the last row: the player's own new
    /// message always does, anything else only while the reader is there.
    public func follows(from old: ConversationRow.ID?, in rows: [ConversationRow]) -> Bool {
        guard !isFollowing else { return true }
        guard case .bubble(let last) = rows.last, last.isMine else { return false }
        return rows.dropLast().contains { $0.id == old }
    }
}
