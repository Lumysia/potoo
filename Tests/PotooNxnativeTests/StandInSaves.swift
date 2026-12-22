import Foundation
import PotooInterface
@testable import PotooNxnative

/// Save calls for a runtime under test: nothing is saved anywhere until a type says otherwise.
protocol StandInSaves: SaveCalls {}

extension StandInSaves {
    func report(of title: TitleID, part: SavePart, cloud: SaveCloudPlace?) throws(Reason) -> SaveReport { SaveReport(local: nil, cloud: nil) }
    func exportCloud(of title: TitleID, part: SavePart, cloud: SaveCloudPlace, to target: URL) throws(Reason) {}
    func send(of title: TitleID, part: SavePart, cloud: SaveCloudPlace) throws(Reason) -> Bool { true }
    func restore(of title: TitleID, part: SavePart, from source: URL) throws(Reason) -> SaveVersion { throw Reason.unsupported }
    func exportLocal(of title: TitleID, part: SavePart, to target: URL) throws(Reason) {}
    func erase(_ title: TitleID, part: SavePart) throws(Reason) {}
    func hash(of save: URL) throws(Reason) -> String? { nil }
    func separate(_ title: TitleID, kinds: Set<SaveKind>) throws(Reason) -> JointSave? { nil }
    func separateCopy(_ copy: URL, kinds: Set<SaveKind>, into target: URL) throws(Reason) -> JointSave? { nil }
    func separateCloud(_ title: TitleID, kinds: Set<SaveKind>, from folder: URL, slot: UserSlot, into cloud: SaveCloudPlace) throws(Reason) -> JointSave? { nil }
}
