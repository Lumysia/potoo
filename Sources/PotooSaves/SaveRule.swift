import Foundation
import PotooInterface

/// The pre-launch rule. A save is taken without asking only when the history has one line of
/// play and both copies lie on it; then the copy at its head wins. A fork, a copy the history
/// doesn't know, or a cloud behind what another device recorded is always a question.
enum SaveRule {
    static func check(local: SaveVersion?, cloud: SaveVersion?, lineage: SaveLineage, expected: Digest?, device: DeviceID, alwaysAsk: Bool) -> SaveCheck {
        if let expected, cloud?.digest != expected, local?.digest != expected {
            return .ask(.cloudBehind(expected: expected, cloud: cloud))
        }
        let heads = lineage.heads
        if lineage.forked { return .ask(.fork(heads: heads, local: local, cloud: cloud)) }
        guard let cloud else {
            let othersWrote = lineage.entries.contains { $0.device != device }
            guard othersWrote, let head = heads.first else { return .ready(SaveDecision(choice: .local)) }
            return .ask(.cloudBehind(expected: head.digest, cloud: nil))
        }
        if local?.digest == cloud.digest { return .ready(SaveDecision(choice: .local, against: cloud.digest)) }
        guard lineage.knows(cloud.digest) else { return .ask(.cloudUnknown(heads: heads, local: local, cloud: cloud)) }
        guard let local else { return .ready(SaveDecision(choice: .cloud, against: cloud.digest)) }
        guard !alwaysAsk, let head = heads.first, lineage.isOnPath(local.digest, to: head), lineage.isOnPath(cloud.digest, to: head) else {
            return .ask(.fork(heads: heads, local: local, cloud: cloud))
        }
        if cloud.digest == head.digest { return .ready(SaveDecision(choice: .cloud, against: cloud.digest)) }
        if local.digest == head.digest { return .ready(SaveDecision(choice: .local, against: cloud.digest)) }
        return .ask(.cloudBehind(expected: head.digest, cloud: cloud))
    }
}
