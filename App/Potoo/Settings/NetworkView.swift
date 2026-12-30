import PotooAppModel
import SwiftUI
import BurrowCore

struct NetworkView: View {
    @State private var model: NetworkModel
    @State private var adding: ServerList?

    init(model: NetworkModel) {
        _model = State(initialValue: model)
    }

    var body: some View {
        SettingsForm {
            NetworkCheckSection(model: model)
            Section {
                Toggle("Relays Only", isOn: Binding(get: { model.isRelayOnly }, set: { isOn in Task { await model.setRelayOnly(isOn) } }))
                    .controllerFocus()
            } footer: {
                Text("Friends, strangers, and room hosts never see this device’s IP address, but relays and other servers do. Games and calls are slower, and public relays limit how much goes through.")
            }
            ForEach(ServerList.allCases, id: \.self) { list in
                Section {
                    ForEach(model.servers[list] ?? [], id: \.url) { server in
                        HStack {
                            ServerStatus(name: ServerHealth.name(of: server.url), health: model.health(of: server, in: list))
                            Spacer()
                            if server.isDefault {
                                Text("Default").foregroundStyle(.secondary)
                            }
                        }
                        .controllerFocus()
                        .rowActions(title: Text(verbatim: ServerHealth.name(of: server.url)), model.canRemove(server, from: list) ? [
                            Choice(id: "remove", title: Text("Remove"), systemImage: "trash", role: .destructive) { Task { await model.remove(server, from: list) } },
                        ] : [])
                    }
                    Button("Add Address") { adding = list }
                        .controllerFocus { adding = list }
                    AsyncButton("Restore Defaults") { await model.restoreDefaults(list) }
                        .controllerFocus()
                } header: {
                    Text(list.title)
                } footer: {
                    Text(list.footer)
                }
            }
            Section {} footer: {
                Text("Changes to these servers take effect the next time Potoo starts.")
            }
        }
        .busyScope()
        .navigationTitle("Network")
        .task { await model.reload() }
        .task(id: model.servers) { await model.followHealth() }
        .failureAlert(model.failure, covered: adding != nil) { model.failure = nil }
        .presentsSheet(item: $adding) { list in AddServerView(model: model, list: list).sheetSize() }
    }
}

private struct ServerStatus: View {
    let name: String
    let health: ServerHealth?

    var body: some View {
        Label {
            VStack(alignment: .leading) {
                Text(verbatim: name)
                Text(health?.summary ?? "Checking…")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        } icon: {
            Image(systemName: health?.state == .connected || health?.isAnswering == false ? "circle.fill" : "circle")
                .imageScale(.small)
                .foregroundStyle(color)
                .accessibilityHidden(true)
        }
        .accessibilityElement(children: .combine)
    }

    private var color: Color {
        guard let health else { return .secondary }
        return health.isAnswering ? Theme.success : Theme.failure
    }
}

extension ServerList: @retroactive Identifiable {
    public var id: String { rawValue }

    var title: LocalizedStringResource {
        switch self {
        case .relays: "Connection Relays"
        case .nostrRelays: "Nostr Relays"
        case .pkarrRelays: "Pkarr Relays"
        }
    }

    var footer: LocalizedStringResource {
        switch self {
        case .relays: "Keep at least one relay."
        case .nostrRelays: "Hold messages for people who are offline."
        case .pkarrRelays: "Where your devices publish how to reach them."
        }
    }
}

private struct AddServerView: View {
    let model: NetworkModel
    let list: ServerList
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""

    var body: some View {
        NavigationStack {
            SettingsForm {
                Section {
                    TextField("Address", text: $text, prompt: Text(verbatim: "https://relay.example.net"))
                        .autocorrectionDisabled()
                        #if os(iOS)
                        .textInputAutocapitalization(.never)
                        .keyboardType(.URL)
                        #endif
                        .disabledWhileBusy()
                        .controllerField()
                    AsyncButton("Test Connection") {
                        if let url { await model.test(url, for: list) }
                    }
                    .controllerFocus()
                    .disabled(url == nil)
                } footer: {
                    switch model.result(of: url, for: list) {
                    case .reachable(let latency):
                        Text("Reachable in \(latency.formatted(.units(allowed: [.milliseconds], width: .abbreviated))).")
                    case .unreachable(let why):
                        Text("Couldn’t reach it: \(why)").foregroundStyle(Theme.failure)
                    case nil:
                        Text("Only changes this device.")
                    }
                }
            }
            .busyScope()
            .failureAlert(model.failure) { model.failure = nil }
            .navigationTitle(list.title)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    AsyncButton("Add") {
                        if let url, await model.add(url, to: list) { dismiss() }
                    }
                    .defaultButton()
                    .controllerFocus(isInBar: true)
                    .disabled(!isReachable)
                }
            }
        }
    }

    private var url: URL? {
        URL(string: text.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.scheme == nil ? nil : $0 }
    }

    private var isReachable: Bool {
        if case .reachable = model.result(of: url, for: list) { true } else { false }
    }
}
