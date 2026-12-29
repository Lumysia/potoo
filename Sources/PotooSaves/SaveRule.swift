import Foundation
import PotooInterface

enum SaveRule {
    static func check(local: SaveVersion?, cloud: SaveVersion?, lineage: SaveLineage, leftOpen: Set<String> = [], expected: Digest?, alwaysAsk: Bool) -> SaveCheck {
        if let expected, ![local, cloud].contains(where: { $0.map { lineage.descends($0.digest, from: expected) } ?? false }) {
            return .ask(.cloudBehind(newest: lineage.version(of: expected), cloud: cloud))
        }
        let heads = lineage.heads(without: leftOpen, here: [local, cloud])
        if heads.areApart { return .ask(.between(local, cloud, heads: heads, in: lineage)) }
        func behind(_ taken: Digest?) -> SaveCheck? {
            guard let tip = heads.first, taken != tip.digest else { return nil }
            return .ask(.cloudBehind(newest: tip, cloud: cloud))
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
            return .ask(.between(local, cloud, heads: heads, in: lineage))
        }
        if cloud.digest == head.digest { return .ready(SaveDecision(choice: .cloud, against: cloud.digest)) }
        if local.digest == head.digest { return .ready(SaveDecision(choice: .local, against: cloud.digest)) }
        return .ask(.cloudBehind(newest: head, cloud: cloud))
    }
}
