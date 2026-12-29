import Foundation
import PotooSigning

/// Whether this copy of the app updates itself from the feed its `Info.plist` names.
public enum UpdateOffer: Sendable {
    case feed
    /// A release somebody signed again with their Apple developer account. The next release would
    /// replace that signature, and what it gives, iCloud among it, would go with it.
    case signedAgain
    case none

    /// The key that signs the releases. Somebody who signs a release again with a key of their own
    /// in it gets the updates they sign, whatever feed they come from.
    static let releaseKey = "7K0pfemqa7AG2/L1Z3QlSboTkkao9OKemiZFz3d0blk="

    /// `team` is the Apple developer team that signed this copy, which a release doesn't have.
    public init(feed: String?, key: String?, team: String?) {
        self = if feed == nil { .none } else if team != nil, key == Self.releaseKey { .signedAgain } else { .feed }
    }

    #if os(macOS)
    public static let running = UpdateOffer(
        feed: Bundle.main.object(forInfoDictionaryKey: "SUFeedURL") as? String,
        key: Bundle.main.object(forInfoDictionaryKey: "SUPublicEDKey") as? String,
        team: AppSignature.running.team
    )
    #endif
}
