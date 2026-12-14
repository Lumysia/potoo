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
        Form {
            ForEach(ServerList.allCases, id: \.self) { list in
                Section {
                    ForEach(model.servers[list] ?? [], id: \.url) { server in
                        HStack {
                            Text(verbatim: server.url.host() ?? server.url.absoluteString)
                            Spacer()
                            if server.isDefault {
                                Text("Default").foregroundStyle(.secondary)
                            }
                        }
                        .swipeActions {
                            if model.canRemove(server, from: list) {
                                AsyncButton("Remove", role: .destructive) { await model.remove(server, from: list) }
                            }
                        }
                        .contextMenu {
                            if model.canRemove(server, from: list) {
                                AsyncButton("Remove", systemImage: "trash", role: .destructive) { await model.remove(server, from: list) }
                            }
                        }
                    }
                    Button("Add Address") { adding = list }
                    AsyncButton("Restore Defaults") { await model.restoreDefaults(list) }
                } header: {
                    Text(list.title)
                } footer: {
                    Text(list.footer)
                }
            }
            Section {} footer: {
                Text("Changes take effect the next time Potoo starts.")
            }
        }
        .formStyle(.grouped)
        .busyScope()
        .navigationTitle("Network")
        .task { await model.reload() }
        .sheet(item: $adding) { list in AddServerView(model: model, list: list).sheetSize() }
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
        case .relays: "Relays connect your devices and friends when a direct path isn’t possible. Keep at least one."
        case .nostrRelays: "Where offline messages and public room notices are left for others to pick up."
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
            Form {
                Section {
                    TextField("Address", text: $text, prompt: Text(verbatim: "https://relay.example.net"))
                        .autocorrectionDisabled()
                        #if os(iOS)
                        .textInputAutocapitalization(.never)
                        .keyboardType(.URL)
                        #endif
                        .disabledWhileBusy()
                    AsyncButton("Test Connection") {
                        if let url { await model.test(url, for: list) }
                    }
                    .disabled(url == nil)
                } footer: {
                    switch model.probe {
                    case .reachable(let latency):
                        Text("Reachable in \(latency.formatted(.units(allowed: [.milliseconds], width: .abbreviated))).")
                    case .unreachable(let why):
                        Text("Couldn’t reach it: \(why)").foregroundStyle(.red)
                    case nil:
                        Text("Potoo tests an address before adding it. This only changes this device.")
                    }
                }
            }
            .formStyle(.grouped)
            .busyScope()
            .navigationTitle(list.title)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    AsyncButton("Add") {
                        if let url, await model.add(url, to: list) { dismiss() }
                    }
                    .disabled(!isReachable)
                }
            }
        }
    }

    private var url: URL? {
        URL(string: text.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.scheme == nil ? nil : $0 }
    }

    private var isReachable: Bool {
        if case .reachable = model.probe { true } else { false }
    }
}
