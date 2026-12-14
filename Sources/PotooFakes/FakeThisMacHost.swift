import Foundation
import PotooInterface

/// A Mac build host switch that turns on and off in memory; `refusal` makes the next turn-on fail.
public actor FakeThisMacHost: ThisMacHost {
    public private(set) var current: ThisMacHostState = .off
    public var refusal: Reason?
    public private(set) var archives = false

    public init() {}

    public func refuse(with reason: Reason?) {
        refusal = reason
    }

    public func state() async -> ThisMacHostState {
        current
    }

    public func turnOn(folder: URL) async throws(Reason) {
        if let refusal { throw refusal }
        current = .on(folder: folder, name: "Fake build host")
    }

    public func turnOff() async throws(Reason) {
        current = .off
    }

    public func makesPipelineArchives() async -> Bool {
        archives
    }

    public func setMakesPipelineArchives(_ on: Bool) async throws(Reason) {
        archives = on
    }
}
