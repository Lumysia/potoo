import BurrowCore
import Foundation
import Observation

@Observable
public final class NetworkModel: BurrowActing {
    public let burrow: Burrow
    public private(set) var servers: [ServerList: [Server]] = [:]
    /// What each server last answered, for the page that follows them.
    private var health: [ServerList: [URL: ServerHealth]] = [:]
    public private(set) var isRelayOnly = false
    public private(set) var report: NetworkReport?
    private var tested: Tested?
    public var failure: BurrowError?
    private let options: NetworkOptionChanges
    private var relayChanges = 0

    private struct Tested {
        var url: URL
        var list: ServerList
        var result: ProbeResult?
    }

    init(burrow: Burrow, options: NetworkOptionChanges) {
        self.burrow = burrow
        self.options = options
    }

    public func reload() async {
        let settings = await burrow.network.settings()
        if servers != settings.servers { report = nil }
        servers = settings.servers
        health = health.reduce(into: [:]) { kept, known in
            let listed = Set(servers[known.key, default: []].map(\.url))
            kept[known.key] = known.value.filter { listed.contains($0.key) }
        }
        if relayChanges == 0 { isRelayOnly = settings.options.relayOnly }
    }

    /// Keeps `health` current until the page goes away or its servers change.
    public func followHealth() async {
        guard !servers.isEmpty else { return }
        for await answers in burrow.network.health() {
            for answer in answers { health[answer.list, default: [:]][answer.url] = answer }
        }
    }

    public func health(of server: Server, in list: ServerList) -> ServerHealth? {
        health[list]?[server.url]
    }

    public func setRelayOnly(_ isOn: Bool) async {
        (isRelayOnly, failure, report) = (isOn, nil, nil)
        relayChanges += 1
        await perform { () async throws(BurrowError) in
            try await options.make(on: burrow) { $0.relayOnly = isOn }.get()
        }
        relayChanges -= 1
        await reload()
    }

    public func check() async {
        let checked = await burrow.network.check()
        guard !Task.isCancelled, checked.isRelayOnly == isRelayOnly else { return }
        report = checked
    }

    public func canRemove(_ server: Server, from list: ServerList) -> Bool {
        list != .relays || (servers[list]?.count ?? 0) > 1
    }

    public func test(_ url: URL, for list: ServerList) async {
        tested = Tested(url: url, list: list)
        let result = await burrow.network.probe(url, for: list)
        if tested?.url == url, tested?.list == list { tested?.result = result }
    }

    public func result(of url: URL?, for list: ServerList) -> ProbeResult? {
        tested?.url == url && tested?.list == list ? tested?.result : nil
    }

    public func add(_ url: URL, to list: ServerList) async -> Bool {
        guard case .reachable = result(of: url, for: list) else { return false }
        let isAdded = await change { () async throws(BurrowError) in try await self.burrow.network.add(url, to: list, token: nil) }
        if isAdded { tested = nil }
        return isAdded
    }

    public func remove(_ server: Server, from list: ServerList) async {
        guard canRemove(server, from: list) else { return }
        await change { () async throws(BurrowError) in try await self.burrow.network.remove(server.url, from: list) }
    }

    public func restoreDefaults(_ list: ServerList) async {
        await change { () async throws(BurrowError) in try await self.burrow.network.restoreDefaults(list) }
    }

    @discardableResult
    private func change(function: String = #function, _ action: () async throws(BurrowError) -> Void) async -> Bool {
        failure = nil
        let isDone = await perform(function: function, action) != nil
        await reload()
        return isDone
    }
}

extension ServerHealth {
    /// The host as people write it, without the dot that ends a full domain name.
    public static func name(of url: URL) -> String {
        guard let host = url.host() else { return url.absoluteString }
        return host.hasSuffix(".") ? String(host.dropLast()) : host
    }

    public var isAnswering: Bool { state == .connected || state == .reachable }
}
