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
                        .controllerFocus()
                        .rowActions(title: Text(verbatim: server.url.host() ?? server.url.absoluteString), model.canRemove(server, from: list) ? [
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
                Text("Changes take effect the next time Potoo starts.")
            }
        }
        .busyScope()
        .navigationTitle("Network")
        .task { await model.reload() }
        .failureAlert(model.failure, covered: adding != nil) { model.failure = nil }
        .presentsSheet(item: $adding) { list in AddServerView(model: model, list: list).sheetSize() }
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
