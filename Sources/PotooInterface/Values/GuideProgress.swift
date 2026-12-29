import Foundation

/// How far this device's setup guide has come. It belongs to the device, not to a player: a
/// device is set up once.
public struct GuideProgress: Codable, Hashable, Sendable {
    public enum Standing: String, Codable, Sendable {
        /// The app opens with the guide.
        case open
        /// The player left it for later and finds it again where the first game would be.
        case later
        case finished
    }

    public var standing: Standing
    /// The page it goes on with; nil at its beginning, and a page this version doesn't know counts
    /// as nil.
    public var page: String?
    /// Whether the app may still ask by itself to send notifications: not once the player passed
    /// the guide's question.
    public var asksForNotices: Bool

    public init(standing: Standing = .open, page: String? = nil, asksForNotices: Bool = true) {
        self.standing = standing
        self.page = page
        self.asksForNotices = asksForNotices
    }

    /// A device that was in use before there was a guide.
    public static let inUse = GuideProgress(standing: .finished)
}
