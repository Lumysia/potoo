import PotooInterface

/// The system's side of one permission: what it reports, and what the person answers when asked.
public actor FakePermission {
    public private(set) var state: PermissionState
    public private(set) var asks = 0
    public private(set) var reads = 0
    private var answer = PermissionState.allowed

    public init(_ state: PermissionState = .notAsked) {
        self.state = state
    }

    public nonisolated func permission(_ id: PermissionID, isTriedOut: Bool = false) -> Permission {
        Permission(id, title: LocalizedText(["en": id.rawValue]), purpose: "Made up", symbol: "star", isTriedOut: isTriedOut, state: { await self.read() }, ask: { await self.askPerson() })
    }

    public func willAnswer(_ state: PermissionState) {
        answer = state
    }

    /// The person changes it in the system's settings.
    public func change(to state: PermissionState) {
        self.state = state
    }

    private func read() -> PermissionState {
        reads += 1
        return state
    }

    private func askPerson() -> PermissionState {
        asks += 1
        if state == .notAsked { state = answer }
        return state
    }
}
