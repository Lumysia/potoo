import PotooInterface

public actor FakeStandby: Standby {
    public private(set) var opensAtLogin = false
    public private(set) var isKeptRunning = false
    private var refusal: Reason?
    private var isApproved = true

    public init() {}

    public func refuse(_ reason: Reason?) { refusal = reason }

    public func approve(_ approved: Bool) { isApproved = approved }

    public func setOpensAtLogin(_ on: Bool) async throws(Reason) {
        if let refusal { throw refusal }
        opensAtLogin = on
    }

    public func loginItem() async -> LoginItem {
        guard opensAtLogin else { return .off }
        return isApproved ? .on : .needsApproval
    }

    public func keepRunning(_ on: Bool) async { isKeptRunning = on }
}
