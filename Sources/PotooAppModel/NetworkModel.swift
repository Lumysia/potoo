import Foundation
import Observation
import class BurrowCore.Burrow
import enum BurrowCore.BurrowError
import enum BurrowCore.ProbeResult
import struct BurrowCore.Server
import enum BurrowCore.ServerList

@Observable
public final class NetworkModel {
    public let burrow: Burrow
    public private(set) var servers: [ServerList: [Server]] = [:]
    private var tested: Tested?
    public var failure: BurrowError?

    private struct Tested {
        var url: URL
        var list: ServerList
        var result: ProbeResult?
    }

    public init(burrow: Burrow) {
        self.burrow = burrow
    }

    public func reload() async {
        servers = await burrow.network.settings().servers
    }

    public func canRemove(_ server: Server, from list: ServerList) -> Bool {
        list != .relays || (servers[list]?.count ?? 0) > 1
    }

    public func test(_ url: URL, for list: ServerList) async {
        tested = Tested(url: url, list: list)
        let result = await burrow.network.probe(url, for: list, token: nil)
        if tested?.url == url, tested?.list == list { tested?.result = result }
    }

    /// What testing this very address for this list gave; nil until it was tested.
    public func result(of url: URL?, for list: ServerList) -> ProbeResult? {
        tested?.url == url && tested?.list == list ? tested?.result : nil
    }

    public func add(_ url: URL, to list: ServerList) async -> Bool {
        guard case .reachable = result(of: url, for: list) else { return false }
        let isAdded = await run { () async throws(BurrowError) in try await self.burrow.network.add(url, to: list, token: nil) }
        if isAdded { tested = nil }
        return isAdded
    }

    public func remove(_ server: Server, from list: ServerList) async {
        guard canRemove(server, from: list) else { return }
        await run { () async throws(BurrowError) in try await self.burrow.network.remove(server.url, from: list) }
    }

    public func restoreDefaults(_ list: ServerList) async {
        await run { () async throws(BurrowError) in try await self.burrow.network.restoreDefaults(list) }
    }

    @discardableResult
    private func run(function: String = #function, _ action: () async throws(BurrowError) -> Void) async -> Bool {
        failure = nil
        let outcome = await outcome(function: function, action)
        if case .failure(let error) = outcome { failure = error }
        await reload()
        return if case .success = outcome { true } else { false }
    }
}
