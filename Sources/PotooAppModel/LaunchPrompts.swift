import Observation
import PotooInterface

@MainActor
@Observable
public final class LaunchPrompts: LaunchDecisions {
    public enum Prompt: Hashable, Sendable {
        case save(SaveQuestion)
        case warning(Reason)
    }

    public private(set) var current: Prompt?
    private var pendingSave: CheckedContinuation<SaveChoice?, Never>?
    private var pendingWarning: CheckedContinuation<Bool, Never>?

    public init() {}

    public nonisolated func answer(_ question: SaveQuestion) async -> SaveChoice? {
        await ask(question)
    }

    public nonisolated func proceed(despite warning: Reason) async -> Bool {
        await warn(warning)
    }

    private func ask(_ question: SaveQuestion) async -> SaveChoice? {
        dismiss()
        current = .save(question)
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
