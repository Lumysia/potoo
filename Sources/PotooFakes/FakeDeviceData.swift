import PotooInterface

public actor FakeDeviceData: DeviceData {
    public private(set) var erasures = 0
    public private(set) var quits = 0
    private var refusal: Reason?
    private let kept: DeviceContents

    public init(_ contents: DeviceContents = DeviceContents(games: 21_000_000_000, others: 640_000_000)) {
        kept = contents
    }

    public func refuse(with reason: Reason?) {
        refusal = reason
    }

    public func contents() async -> DeviceContents {
        kept
    }

    public func erase() async throws(Reason) {
        if let refusal { throw refusal }
        erasures += 1
    }

    public func quit() async {
        quits += 1
    }
}
