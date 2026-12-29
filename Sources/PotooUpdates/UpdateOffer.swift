/// Whether this copy of Potoo gets its updates from the releases.
public enum UpdateOffer: Sendable {
    case releases
    /// A release somebody signed again with their Apple developer account. The next release would
    /// replace that signature, and what it gives, iCloud among it, would go with it.
    case signedAgain
    case none

    /// A release names a feed and has no team, which only Apple's certificates give.
    public init(hasFeed: Bool, team: String?) {
        self = if !hasFeed { .none } else if team != nil { .signedAgain } else { .releases }
    }
}
