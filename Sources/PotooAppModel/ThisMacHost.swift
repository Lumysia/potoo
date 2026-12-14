import Foundation
import Observation
import PotooInterface

@Observable
public final class ThisMacHostModel {
    public private(set) var state: ThisMacHostState = .off
    public private(set) var makesPipelineArchives = false
    public var failure: Reason?
    private let host: any ThisMacHost

    public init(host: any ThisMacHost) {
        self.host = host
    }

    public var isOn: Bool {
        if case .off = state { false } else { true }
    }

    public func reload() async {
        state = await host.state()
        makesPipelineArchives = await host.makesPipelineArchives()
    }

    public func setMakesPipelineArchives(_ on: Bool) async {
        failure = await attempt { try await self.host.setMakesPipelineArchives(on) }
        await reload()
    }

    public func turnOn(folder: URL) async {
        failure = await attempt { try await self.host.turnOn(folder: folder) }
        await reload()
    }

    public func turnOff() async {
        failure = await attempt { try await self.host.turnOff() }
        await reload()
    }
}
