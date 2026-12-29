import Foundation

/// A question about saves that only the player can answer before launch.
public enum SaveQuestion: Hashable, Sendable {
    /// The save forked: the heads are the lines of play, each saying the device it came from.
    case fork(heads: [SaveLineageEntry], offers: [SaveOffer])
    /// Another device made a newer save than this device and the cloud have: wait for it, or go on
    /// from an older one. `newest` is the history's entry for that save, nil while the history
    /// hasn't arrived either; it says which device holds the save and when it was made.
    case cloudBehind(newest: SaveLineageEntry?, offers: [SaveOffer])
    /// The cloud holds a save and this device can't tell how it got there, because its history hasn't
    /// arrived or can't be read whole: wait for it, or choose between it and the line of play this
    /// device knows (`heads`).
    case cloudUnknown(heads: [SaveLineageEntry], offers: [SaveOffer])
    /// What the cloud holds for this save can't be read: it is damaged or hasn't arrived whole. Wait
    /// for it, or put the save here in its place. `heads` as for `cloudUnknown`.
    case cloudDamaged(heads: [SaveLineageEntry], offers: [SaveOffer])
    /// `local` is the save here, which playing offline goes on from.
    case cloudUnavailable(Reason, local: SaveVersion?)

    /// The copies the player can go on from. With none, only a new game without the cloud is left.
    public var offers: [SaveOffer] {
        switch self {
        case .fork(_, let offers), .cloudBehind(_, let offers), .cloudUnknown(_, let offers), .cloudDamaged(_, let offers): offers
        case .cloudUnavailable: []
        }
    }

    /// The lines of play whose save is on another device only, so an answer can't settle them.
    public var missing: [SaveLineageEntry] {
        switch self {
        case .fork(let heads, let offers), .cloudUnknown(let heads, let offers), .cloudDamaged(let heads, let offers):
            heads.filter { head in offers.contains { $0.decision.leavesOpen.contains(head.id) } }
        case .cloudBehind(let newest, _): newest.map { [$0] } ?? []
        case .cloudUnavailable: []
        }
    }

    /// The newest save the question says hasn't arrived.
    public var awaited: SaveLineageEntry? {
        missing.max { ($0.at, $0.id) < ($1.at, $1.id) }
    }

    /// The decision an answer makes: that of the copy it takes, or playing offline, which settles
    /// nothing and leaves nothing open.
    public func decision(_ answer: SaveChoice) -> SaveDecision {
        offers.first { $0.choice == answer }?.decision ?? SaveDecision(choice: .offline)
    }
}

/// A copy the player can go on from, and the decision that takes it.
public struct SaveOffer: Hashable, Sendable {
    public var copy: SaveVersion
    /// Whether play went on from this copy elsewhere, so it isn't the end of any line of play.
    public var isOlder: Bool
    public var decision: SaveDecision

    public var choice: SaveChoice { decision.choice }

    public init(copy: SaveVersion, isOlder: Bool = false, decision: SaveDecision) {
        self.copy = copy
        self.isOlder = isOlder
        self.decision = decision
    }
}

/// Which copy a session starts from, the two copies that were compared, whether the cloud's couldn't
/// be read, the versions a player's choice settles, and the heads it leaves open because their save
/// isn't here.
public struct SaveDecision: Hashable, Sendable {
    public var choice: SaveChoice
    public var here: Digest?
    public var against: Digest?
    public var isCloudDamaged: Bool
    public var settles: [String]
    public var leavesOpen: [String]

    public init(choice: SaveChoice, here: Digest? = nil, against: Digest? = nil, isCloudDamaged: Bool = false, settles: [String] = [], leavesOpen: [String] = []) {
        self.choice = choice
        self.here = here
        self.against = against
        self.isCloudDamaged = isCloudDamaged
        self.settles = settles
        self.leavesOpen = leavesOpen
    }

    /// Whether taking its copy replaces a different one.
    public var replacesACopy: Bool {
        guard choice != .offline, let here, let against else { return false }
        return here != against
    }

    /// Whether the copies are still the ones this was decided on.
    public func holds(for report: SaveReport) -> Bool {
        report.local?.digest == here && report.cloud?.digest == against && report.isCloudDamaged == isCloudDamaged
    }
}

/// The pre-launch comparison of a save on this device with its cloud copy.
public enum SaveCheck: Hashable, Sendable {
    /// No question: launch with this decision, which settles nothing.
    case ready(SaveDecision)
    case ask(SaveQuestion)

    /// Goes ahead without asking only when one copy is the end of the one line of play and the other
    /// lies on it. A cloud copy that lies behind the save here is only passed over when this device
    /// left it there itself: another one may have gone back to it. `leftOpen` are the heads this device's player went on without, `expected` the last
    /// save any of the person's devices recorded.
    public static func comparing(_ report: SaveReport, in lineage: SaveLineage, leftOpen: Set<String> = [], expected: Digest?, alwaysAsk: Bool = false) -> SaveCheck {
        let local = report.local?.digest, cloud = report.cloud?.digest
        let heads = lineage.heads(without: leftOpen, here: [local, cloud])
        let copies = ComparedCopies(report: report, heads: heads, lineage: lineage)
        if let expected, !lineage.knows(expected), local != expected, cloud != expected, !leftOpen.contains(expected.rawValue) {
            var offers = copies.offers
            for index in offers.indices { offers[index].decision.leavesOpen.append(expected.rawValue) }
            return .ask(report.isCloudDamaged ? .cloudDamaged(heads: heads, offers: offers) : .cloudBehind(newest: nil, offers: offers))
        }
        if report.isCloudDamaged { return .ask(.cloudDamaged(heads: heads, offers: copies.offers)) }
        if heads.areApart { return .ask(copies.question) }
        guard let cloud else { return copies.isTip(local) ? copies.ready(.local) : .ask(copies.question) }
        if local == cloud { return copies.isTip(local) ? copies.ready(.local) : .ask(copies.question) }
        guard lineage.isWhole || report.local == nil, lineage.knows(cloud) else { return .ask(.cloudUnknown(heads: heads, offers: copies.offers)) }
        guard let local else { return copies.isTip(cloud) ? copies.ready(.cloud) : .ask(copies.question) }
        guard !alwaysAsk, let head = heads.first, lineage.isOnPath(local, to: head), lineage.isOnPath(cloud, to: head) else { return .ask(copies.question) }
        if cloud == head.digest { return copies.ready(.cloud) }
        guard local == head.digest else { return .ask(copies.question) }
        return report.agreed == cloud ? copies.ready(.local) : .ask(.cloudUnknown(heads: heads, offers: copies.offers))
    }
}

private struct ComparedCopies {
    let report: SaveReport
    let heads: [SaveLineageEntry]
    let lineage: SaveLineage

    private var digests: Set<Digest> { Set([report.local, report.cloud].compactMap { $0?.digest }) }
    private var arrived: [SaveLineageEntry] { heads.filter { digests.contains($0.digest) } }
    private var missing: [SaveLineageEntry] { heads.filter { !digests.contains($0.digest) } }

    func isTip(_ digest: Digest?) -> Bool {
        heads.allSatisfy { $0.digest == digest }
    }

    func ready(_ choice: SaveChoice) -> SaveCheck {
        .ready(SaveDecision(choice: choice, here: report.local?.digest, against: report.cloud?.digest))
    }

    var question: SaveQuestion {
        let offers = offers
        if offers.allSatisfy(\.isOlder) { return .cloudBehind(newest: missing.max { ($0.at, $0.id) < ($1.at, $1.id) }, offers: offers) }
        return .fork(heads: heads, offers: offers)
    }

    var offers: [SaveOffer] {
        let local = report.local, cloud = local?.digest == report.cloud?.digest ? nil : report.cloud
        return [cloud.map { offer(.cloud, $0) }, local.map { offer(.local, $0) }].compactMap { $0 }
    }

    private func offer(_ choice: SaveChoice, _ copy: SaveVersion) -> SaveOffer {
        let isOlder = lineage.knows(copy.digest) && !heads.contains { $0.digest == copy.digest }
        return SaveOffer(copy: copy, isOlder: isOlder, decision: SaveDecision(choice: choice, here: report.local?.digest, against: report.cloud?.digest, isCloudDamaged: report.isCloudDamaged, settles: settled(by: choice, copy.digest), leavesOpen: missing.map(\.id)))
    }

    private func settled(by choice: SaveChoice, _ digest: Digest) -> [String] {
        let turnsDownUnknown = choice == .local && report.cloud.map { !lineage.knows($0.digest) } == true
        if arrived.isEmpty { return lineage.version(of: digest).map { [$0.id] } ?? [] }
        return arrived.allSatisfy { $0.digest == digest } && !turnsDownUnknown ? [] : arrived.map(\.id)
    }
}
