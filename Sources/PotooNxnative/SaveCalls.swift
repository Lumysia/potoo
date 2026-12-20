import Dispatch
import Foundation
import PotooInterface

protocol SaveCalls: Sendable {
    func report(of title: TitleID, slot: UserSlot, cloudFolder: URL) throws(Reason) -> SaveReport
    func exportCloud(of title: TitleID, slot: UserSlot, cloudFolder: URL, to target: URL) throws(Reason)
    func send(of title: TitleID, slot: UserSlot, cloudFolder: URL) throws(Reason) -> Bool
    func restore(of title: TitleID, slot: UserSlot, from source: URL) throws(Reason) -> SaveVersion
    func exportLocal(of title: TitleID, slot: UserSlot, to target: URL) throws(Reason)
    func hash(of save: URL) throws(Reason) -> String?
}

#if canImport(Darwin)
extension SaveStore: SaveCalls {}

func platformSaveCalls(_ places: NxnativePlaces) -> any SaveCalls {
    SaveStore(places: places)
}
#else
struct NoSaveCalls: SaveCalls {
    func report(of title: TitleID, slot: UserSlot, cloudFolder: URL) throws(Reason) -> SaveReport { throw Reason.unsupported }
    func exportCloud(of title: TitleID, slot: UserSlot, cloudFolder: URL, to target: URL) throws(Reason) { throw Reason.unsupported }
    func send(of title: TitleID, slot: UserSlot, cloudFolder: URL) throws(Reason) -> Bool { throw Reason.unsupported }
    func restore(of title: TitleID, slot: UserSlot, from source: URL) throws(Reason) -> SaveVersion { throw Reason.unsupported }
    func exportLocal(of title: TitleID, slot: UserSlot, to target: URL) throws(Reason) { throw Reason.unsupported }
    func hash(of save: URL) throws(Reason) -> String? { throw Reason.unsupported }
}

func platformSaveCalls(_ places: NxnativePlaces) -> any SaveCalls {
    NoSaveCalls()
}
#endif

func offThePool<T: Sendable>(_ work: @escaping @Sendable () throws(Reason) -> T) async throws(Reason) -> T {
    let result: Result<T, Reason> = await withCheckedContinuation { continuation in
        DispatchQueue.global(qos: .userInitiated).async {
            continuation.resume(returning: Result { () throws(Reason) -> T in try work() })
        }
    }
    return try result.get()
}
