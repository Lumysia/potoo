import BurrowCore
import Observation

/// Who has a friend code. The same code read again waits for the lookup under way, another code
/// replaces it, and whoever was found stays until another code is looked up.
@Observable
public final class CodeFinder<Found: Sendable> {
    public private(set) var found: Found?
    private var looking: Task<Result<Found, BurrowError>, Never>?
    private var code: FriendCode?
    private let look: (String) async -> Result<Found, BurrowError>
    private let fail: (BurrowError) -> Void

    init(look: @escaping (String) async -> Result<Found, BurrowError>, fail: @escaping (BurrowError) -> Void) {
        self.look = look
        self.fail = fail
    }

    public var isLooking: Bool { looking != nil }

    public func find(_ text: String) async {
        let wanted = FriendCode(shared: text)
        if let wanted, wanted == code {
            _ = await looking?.value
            return
        }
        looking?.cancel()
        let task = Task { await look(text) }
        (code, found, looking) = (wanted, nil, task)
        let result = await task.value
        guard looking == task else { return }
        looking = nil
        switch result {
        case .success(let found): self.found = found
        case .failure(let error):
            code = nil
            fail(error)
        }
    }
}
