import EngineStandIns
import Foundation
import PotooInterface
import Synchronization
@testable import PotooKeeping
@testable import PotooNxnative

protocol StandInSaves: SaveCalls {}

extension StandInSaves {
    func report(of title: TitleID, part: SavePart, cloud: SaveCloudPlace?) throws(Reason) -> SaveReport { SaveReport(local: nil, cloud: nil) }
    func exportCloud(of title: TitleID, part: SavePart, cloud: SaveCloudPlace, expecting digest: Digest, to target: URL) throws(Reason) {}
    func send(of title: TitleID, part: SavePart, cloud: SaveCloudPlace, over known: Digest?) throws(Reason) -> Bool { true }
    func send(copy: URL, of title: TitleID, part: SavePart, cloud: SaveCloudPlace) throws(Reason) -> Bool { true }
    func allowSend(of title: TitleID, part: SavePart, over digest: Digest?, damage: Digest?, in cloud: SaveCloudPlace) throws(Reason) {}
    func restore(of title: TitleID, part: SavePart, from source: URL) throws(Reason) -> SaveVersion { throw Reason.unsupported }
    func exportLocal(of title: TitleID, part: SavePart, to target: URL) throws(Reason) {}
    func erase(_ title: TitleID, part: SavePart) throws(Reason) {}
    func hash(of save: URL) throws(Reason) -> String? { nil }
    func separate(_ title: TitleID, kinds: Set<SaveKind>) throws(Reason) -> JointSave? { nil }
    func holdsDevice(_ title: TitleID, for person: PersonRef?, first: PersonRef?) throws(Reason) -> Bool { person == first }
    func holdDevice(_ title: TitleID, for person: PersonRef?, first: PersonRef?) throws(Reason) {}
    func separateCopy(_ copy: URL, kinds: Set<SaveKind>, into target: URL) throws(Reason) -> JointSave? { nil }
    func separateCloud(_ title: TitleID, kinds: Set<SaveKind>, from folder: URL, slot: UserSlot, into cloud: SaveCloudPlace) throws(Reason) -> JointSave? { nil }
    func tryOut(_ folder: URL) throws(Reason) {}
    func claimDevice(_ title: TitleID, from folder: URL, into cloud: SaveCloudPlace) throws(Reason) {}
    func bring(_ digest: Digest, of title: TitleID, part: SavePart, from old: SaveCloudPlace, to new: SaveCloudPlace, over known: Digest?) throws(Reason) -> Bool { true }
}

final class SentCopies: StandInSaves {
    private let sent = Mutex<[String]>([])

    var texts: [String] { sent.withLock { $0 } }

    func hash(of save: URL) throws(Reason) -> String? { ShelfOfSaves.text(in: save) }

    func send(copy: URL, of title: TitleID, part: SavePart, cloud: SaveCloudPlace) throws(Reason) -> Bool {
        guard let text = ShelfOfSaves.text(in: SaveCopy.save(in: copy)) else { throw Reason.notFound }
        sent.withLock { $0.append(text) }
        return true
    }
}
