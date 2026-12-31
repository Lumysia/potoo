import BurrowCore
import PotooAppModel
import SwiftUI

struct NetworkCheckSection: View {
    let model: NetworkModel

    var body: some View {
        Section {
            AsyncButton("Check Network") { await model.check() }
                .controllerFocus()
            if let report = model.report {
                Label(report.summary, systemImage: report.symbol)
                ForEach(report.rows) { row in
                    LabeledContent { Text(row.value) } label: { Text(row.title) }
                        .controllerFocus()
                }
                Button("Copy Result") { Pasteboard.copy(report.text, sensitive: false) }
                    .controllerFocus { Pasteboard.copy(report.text, sensitive: false) }
                ShareLink("Share Result", item: report.text)
                    .controllerFocus()
            }
        }
    }
}

extension ServerHealth {
    var summary: LocalizedStringResource {
        let speed = latency.map { $0.formatted(.units(allowed: [.milliseconds], width: .abbreviated)) }
        switch (state, speed) {
        case (.connected, let speed?): return isHome ? "Home relay, connected, \(speed)" : "Connected, \(speed)"
        case (.connected, nil): return isHome ? "Home relay, connected" : "Connected"
        case (.reachable, let speed?): return "Reachable, \(speed)"
        case (.reachable, nil): return "Reachable"
        case (.unreachable, _): return "Can’t be reached"
        case (.invalid, _): return "Not a server address"
        }
    }
}

private struct ReportRow: Identifiable {
    let title: LocalizedStringResource
    let value: LocalizedStringResource

    /// Nothing for what the check didn't find out.
    init?(title: LocalizedStringResource, value: LocalizedStringResource?) {
        guard let value else { return nil }
        self.title = title
        self.value = value
    }

    var id: String { title.key }
}

private extension NetworkReport {
    var summary: LocalizedStringResource {
        switch outlook {
        case .cutOff: "No relay answers. Try another network, or turn your VPN on or off."
        case .signInNeeded: "This network wants you to sign in first. Open a web page to do that."
        case .directLikely: "This device can probably connect to friends directly."
        case .directUncertain: "Direct connections may not always work here. Relays take over when they don’t."
        case .relayed where isRelayOnly: "Everything goes through relays, as you chose."
        case .relayed where proxy == .used: "Everything goes through relays because of your proxy."
        case .relayed: "This network blocks direct connections, so everything goes through relays."
        }
    }

    var symbol: String {
        switch outlook {
        case .cutOff, .signInNeeded: "wifi.exclamationmark"
        case .directLikely: "checkmark.circle"
        case .directUncertain, .relayed: "arrow.triangle.branch"
        }
    }

    var rows: [ReportRow] {
        ServerList.allCases.compactMap { list in
            let listed = servers.filter { $0.list == list }
            guard !listed.isEmpty else { return nil }
            return ReportRow(title: list.title, value: "\(listed.count(where: \.isAnswering)) of \(listed.count) reachable")
        } + [
            ReportRow(title: "Mainline DHT", value: dhtNodes.map { $0 > 0 ? "Connected" : "Can’t be reached" } ?? "Off"),
            ReportRow(title: "Relays Only", value: isRelayOnly ? "On" : "Off"),
            ReportRow(title: "Direct over IPv4", value: directPaths.shown(\.ipv4)),
            ReportRow(title: "Direct over IPv6", value: directPaths.shown(\.ipv6)),
            ReportRow(title: "Router (NAT)", value: router),
            ReportRow(title: "Local Network", value: local),
            ReportRow(title: "Proxy", value: usedProxy),
        ].compactMap(\.self)
    }

    private var router: LocalizedStringResource? {
        guard let directPaths, directPaths.ipv4 || directPaths.ipv6, let varies = directPaths.portVaries else { return nil }
        return varies ? "Makes direct connections hard" : "Allows direct connections"
    }

    private var local: LocalizedStringResource? {
        switch localAccess {
        case .allowed: "Allowed"
        case .denied: "Not Allowed"
        case .off: "Off"
        case .unknown: nil
        }
    }

    private var usedProxy: LocalizedStringResource {
        switch proxy {
        case .none: "Off"
        case .used: "On"
        case .scriptUnread: "The system’s proxy script can’t be read"
        }
    }

    var text: String {
        let servers = servers.map { "\(ServerHealth.name(of: $0.url)): \(String(localized: $0.summary))" }
        let rows = rows.map { "\(String(localized: $0.title)): \(String(localized: $0.value))" }
        return ([String(localized: "Potoo Network Check"), Date.now.formatted(date: .abbreviated, time: .shortened), String(localized: summary), ""] + rows + [""] + servers).joined(separator: "\n")
    }
}

private extension NetworkReport.DirectPaths? {
    func shown(_ way: (NetworkReport.DirectPaths) -> Bool) -> LocalizedStringResource? {
        guard let self else { return nil }
        return way(self) ? "Possible" : "Not Possible"
    }
}
