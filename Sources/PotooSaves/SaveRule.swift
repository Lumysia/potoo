import Foundation
import PotooInterface

/// The pre-launch rule. A save is taken without asking only when the history has one line of
/// play and the copy taken is its tip. A fork, a copy the history doesn't know, or a copy behind
/// the tip or behind what another device recorded is always a question. What a device recorded
/// is behind a copy the history made from it: a restored or converted save goes on from there.
enum SaveRule {
    static func check(local: SaveVersion?, cloud: SaveVersion?, lineage: SaveLineage, expected: Digest?, alwaysAsk: Bool) -> SaveCheck {
        if let expected, ![local, cloud].contains(where: { $0.map { lineage.descends($0.digest, from: expected) } ?? false }) {
            return .ask(.cloudBehind(expected: expected, cloud: cloud))
        }
        let heads = lineage.heads
        if lineage.forked { return .ask(.fork(heads: heads, local: local, cloud: cloud)) }
        let tip = heads.first?.digest
        func behind(_ taken: Digest?) -> SaveCheck? {
            guard let tip, taken != tip else { return nil }
            return .ask(.cloudBehind(expected: tip, cloud: cloud))
        }
        guard let cloud else {
            return behind(local?.digest) ?? .ready(SaveDecision(choice: .local))
        }
        if local?.digest == cloud.digest {
            return behind(cloud.digest) ?? .ready(SaveDecision(choice: .local, against: cloud.digest))
        }
        guard lineage.knows(cloud.digest) else { return .ask(.cloudUnknown(heads: heads, local: local, cloud: cloud)) }
        guard let local else {
            return behind(cloud.digest) ?? .ready(SaveDecision(choice: .cloud, against: cloud.digest))
        }
        guard !alwaysAsk, let head = heads.first, lineage.isOnPath(local.digest, to: head), lineage.isOnPath(cloud.digest, to: head) else {
            return .ask(.fork(heads: heads, local: local, cloud: cloud))
        }
        if cloud.digest == head.digest { return .ready(SaveDecision(choice: .cloud, against: cloud.digest)) }
        if local.digest == head.digest { return .ready(SaveDecision(choice: .local, against: cloud.digest)) }
        return .ask(.cloudBehind(expected: head.digest, cloud: cloud))
    }
}
