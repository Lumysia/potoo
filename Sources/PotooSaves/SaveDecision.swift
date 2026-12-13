import Foundation
import PotooInterface

/// The pre-launch rule. A save is taken without asking only when the merged history has one
/// head and both copies lie on its path; then the copy at the head wins. A fork, a copy the
/// history doesn't know, or a cloud behind what another device recorded is always a question.
enum SaveDecision {
    static func check(local: SaveVersion?, cloud: SaveVersion?, lineage: SaveLineage, expected: Digest?, device: DeviceID, alwaysAsk: Bool) -> SaveCheck {
        if let expected, cloud?.digest != expected, local?.digest != expected {
            return .ask(.cloudBehind(expected: expected, cloud: cloud))
        }
        guard let cloud else {
            let othersWrote = lineage.entries.contains { $0.device != device }
            guard othersWrote, let head = lineage.heads.first else { return .ready(.local, against: nil) }
            return .ask(.cloudBehind(expected: head.digest, cloud: nil))
        }
        if local?.digest == cloud.digest { return .ready(.local, against: cloud.digest) }
        guard lineage.knows(cloud.digest) else { return .ask(.cloudUnknown(local: local, cloud: cloud)) }
        guard let local else { return .ready(.cloud, against: cloud.digest) }
        if alwaysAsk { return .ask(.conflict(local: local, cloud: cloud)) }
        let heads = lineage.heads
        guard heads.count == 1, let head = heads.first, lineage.isOnPath(local.digest, to: head), lineage.isOnPath(cloud.digest, to: head) else {
            return .ask(.conflict(local: local, cloud: cloud))
        }
        if cloud.digest == head.digest { return .ready(.cloud, against: cloud.digest) }
        if local.digest == head.digest { return .ready(.local, against: cloud.digest) }
        return .ask(.cloudBehind(expected: head.digest, cloud: cloud))
    }
}
