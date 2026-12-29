import Observation
import PotooInterface

@MainActor
@Observable
public final class LaunchPrompts: LaunchDecisions {
    nonisolated public enum Prompt: Hashable, Sendable {
        case save(SaveQuestion, SaveKind)
        case warning(Reason)
    }

    public enum Holder: Hashable, Sendable {
        case thisDevice
        case device(String)
        case unknown

        @MainActor
        init(of save: SaveLineageEntry?, services: AppServices) {
            guard let peer = save?.peer, case .ready(let burrow) = services.burrow, let device = burrow.identity.devices.all.first(where: { $0.id.description == peer }) else {
                self = .unknown
                return
            }
            self = device.isThisDevice ? .thisDevice : .device(device.name)
        }
    }

    public private(set) var current: Prompt?
    public private(set) var holder = Holder.unknown
    private var pendingSave: CheckedContinuation<SaveChoice?, Never>?
    private var pendingWarning: CheckedContinuation<Bool, Never>?
    private let holderOf: (SaveLineageEntry?) -> Holder

    public init(holderOf: @escaping (SaveLineageEntry?) -> Holder = { _ in .unknown }) {
        self.holderOf = holderOf
    }

    public nonisolated func answer(_ question: SaveQuestion, about save: SaveKind) async -> SaveChoice? {
        await ask(question, about: save)
    }

    public nonisolated func proceed(despite warning: Reason) async -> Bool {
        await warn(warning)
    }

    private func ask(_ question: SaveQuestion, about save: SaveKind) async -> SaveChoice? {
        dismiss()
        holder = holderOf(question.awaited)
        current = .save(question, save)
        return await withCheckedContinuation { continuation in
            MainActor.assumeIsolated { pendingSave = continuation }
        }
    }

    private func warn(_ warning: Reason) async -> Bool {
        dismiss()
        current = .warning(warning)
        return await withCheckedContinuation { continuation in
            MainActor.assumeIsolated { pendingWarning = continuation }
        }
    }

    public func choose(_ choice: SaveChoice?) {
        let continuation = pendingSave
        pendingSave = nil
        current = nil
        continuation?.resume(returning: choice)
    }

    public func decide(_ goOn: Bool) {
        let continuation = pendingWarning
        pendingWarning = nil
        current = nil
        continuation?.resume(returning: goOn)
    }

    public func dismiss() {
        choose(nil)
        decide(false)
    }
}
