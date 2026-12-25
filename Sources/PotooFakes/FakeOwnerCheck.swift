import PotooInterface

public actor FakeOwnerCheck: OwnerCheck {
    public enum Answer: Sendable {
        case passes
        case fails(Reason)
        case waits
    }

    public private(set) var asked = 0
    private var answer = Answer.passes

    public init() {}

    public func setAnswer(_ answer: Answer) {
        self.answer = answer
    }

    public func confirm(for purpose: String) async throws(Reason) {
        asked += 1
        while case .waits = answer {
            do { try await Task.sleep(for: .milliseconds(5)) } catch { throw .cancelled }
        }
        if case .fails(let reason) = answer { throw reason }
    }
}
