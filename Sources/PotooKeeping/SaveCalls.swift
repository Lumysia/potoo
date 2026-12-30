import Dispatch
import Foundation
import PotooInterface

package protocol SaveCalls: Sendable {
    func report(of title: TitleID, part: SavePart, cloud: SaveCloudPlace?) throws(Reason) -> SaveReport
    func exportCloud(of title: TitleID, part: SavePart, cloud: SaveCloudPlace, expecting digest: Digest, to target: URL) throws(Reason)
    func send(of title: TitleID, part: SavePart, cloud: SaveCloudPlace, over known: Digest?) throws(Reason) -> Bool
    func send(copy: URL, of title: TitleID, part: SavePart, cloud: SaveCloudPlace) throws(Reason) -> Bool
    func allowSend(of title: TitleID, part: SavePart, over digest: Digest?, damage: Digest?, in cloud: SaveCloudPlace) throws(Reason)
    func restore(of title: TitleID, part: SavePart, from source: URL) throws(Reason) -> SaveVersion
    func exportLocal(of title: TitleID, part: SavePart, to target: URL) throws(Reason)
    func erase(_ title: TitleID, part: SavePart) throws(Reason)
    func holdsDevice(_ title: TitleID, for person: PersonRef?, first: PersonRef?) throws(Reason) -> Bool
    func holdDevice(_ title: TitleID, for person: PersonRef?, first: PersonRef?) throws(Reason)
    func hash(of save: URL) throws(Reason) -> String?
    func separate(_ title: TitleID, kinds: Set<SaveKind>) throws(Reason) -> JointSave?
    func separateCopy(_ copy: URL, kinds: Set<SaveKind>, into target: URL) throws(Reason) -> JointSave?
    func separateCloud(_ title: TitleID, kinds: Set<SaveKind>, from folder: URL, slot: UserSlot, into cloud: SaveCloudPlace) throws(Reason) -> JointSave?
    func claimDevice(_ title: TitleID, from folder: URL, into cloud: SaveCloudPlace) throws(Reason)
    func bring(_ digest: Digest, of title: TitleID, part: SavePart, from old: SaveCloudPlace, to new: SaveCloudPlace, over known: Digest?) throws(Reason) -> Bool
    func tryOut(_ folder: URL) throws(Reason)
}

#if canImport(Darwin)
extension SaveStore: SaveCalls {}

package func platformSaveCalls(_ places: EngineFolders) -> any SaveCalls {
    SaveStore(places: places)
}
#else
struct NoSaveCalls: SaveCalls {
    func report(of title: TitleID, part: SavePart, cloud: SaveCloudPlace?) throws(Reason) -> SaveReport { throw Reason.unsupported }
    func exportCloud(of title: TitleID, part: SavePart, cloud: SaveCloudPlace, expecting digest: Digest, to target: URL) throws(Reason) { throw Reason.unsupported }
    func send(of title: TitleID, part: SavePart, cloud: SaveCloudPlace, over known: Digest?) throws(Reason) -> Bool { throw Reason.unsupported }
    func send(copy: URL, of title: TitleID, part: SavePart, cloud: SaveCloudPlace) throws(Reason) -> Bool { throw Reason.unsupported }
    func allowSend(of title: TitleID, part: SavePart, over digest: Digest?, damage: Digest?, in cloud: SaveCloudPlace) throws(Reason) { throw Reason.unsupported }
    func restore(of title: TitleID, part: SavePart, from source: URL) throws(Reason) -> SaveVersion { throw Reason.unsupported }
    func exportLocal(of title: TitleID, part: SavePart, to target: URL) throws(Reason) { throw Reason.unsupported }
    func erase(_ title: TitleID, part: SavePart) throws(Reason) { throw Reason.unsupported }
    func holdsDevice(_ title: TitleID, for person: PersonRef?, first: PersonRef?) throws(Reason) -> Bool { throw Reason.unsupported }
    func holdDevice(_ title: TitleID, for person: PersonRef?, first: PersonRef?) throws(Reason) { throw Reason.unsupported }
    func hash(of save: URL) throws(Reason) -> String? { throw Reason.unsupported }
    func separate(_ title: TitleID, kinds: Set<SaveKind>) throws(Reason) -> JointSave? { throw Reason.unsupported }
    func separateCopy(_ copy: URL, kinds: Set<SaveKind>, into target: URL) throws(Reason) -> JointSave? { throw Reason.unsupported }
    func separateCloud(_ title: TitleID, kinds: Set<SaveKind>, from folder: URL, slot: UserSlot, into cloud: SaveCloudPlace) throws(Reason) -> JointSave? { throw Reason.unsupported }
    func claimDevice(_ title: TitleID, from folder: URL, into cloud: SaveCloudPlace) throws(Reason) { throw Reason.unsupported }
    func bring(_ digest: Digest, of title: TitleID, part: SavePart, from old: SaveCloudPlace, to new: SaveCloudPlace, over known: Digest?) throws(Reason) -> Bool { throw Reason.unsupported }
    func tryOut(_ folder: URL) throws(Reason) { throw Reason.unsupported }
}

package func platformSaveCalls(_ places: EngineFolders) -> any SaveCalls {
    NoSaveCalls()
}
#endif

package func offThePool<T: Sendable>(_ work: @escaping @Sendable () throws(Reason) -> T) async throws(Reason) -> T {
    let result: Result<T, Reason> = await withCheckedContinuation { continuation in
        DispatchQueue.global(qos: .userInitiated).async {
            continuation.resume(returning: Result { () throws(Reason) -> T in try work() })
        }
    }
    return try result.get()
}
