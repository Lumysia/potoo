import Foundation
import PotooInterface

public actor FakeSaveSync: SaveSync {
    private var current: SaveSyncState
    private var refusal: Reason?
    private var isHeld = false
    private var held: [CheckedContinuation<Void, Never>] = []
    public private(set) var chosen: [SaveSyncTarget] = []

    public init(_ state: SaveSyncState = SaveSyncState(choice: .iCloud, offersICloud: true)) {
        current = state
    }

    public func set(_ state: SaveSyncState) {
        current = state
    }

    public func refuse(with reason: Reason?) {
        refusal = reason
    }

    /// Whether choosing waits, as it does while saves are copied.
    public func hold(_ isHeld: Bool) {
        self.isHeld = isHeld
        guard !isHeld else { return }
        for waiting in held { waiting.resume() }
        held = []
    }

    public func state() async -> SaveSyncState { current }

    public func choose(_ target: SaveSyncTarget) async throws(Reason) {
        chosen.append(target)
        if isHeld { await withCheckedContinuation { held.append($0) } }
        if let refusal { throw refusal }
        current.trouble = nil
        current.choice = switch target {
        case .iCloud: .iCloud
        case .folder(let folder): .folder(folder.lastPathComponent)
        case .thisDevice: .thisDevice
        }
    }
}
