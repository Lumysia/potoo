import PotooAppModel
import PotooInterface
import SwiftUI

struct AddGameView: View {
    @State private var model: AddGameModel
    @Environment(\.dismiss) private var dismiss

    init(model: AddGameModel) {
        _model = State(initialValue: model)
    }

    var body: some View {
        NavigationStack {
            Group {
                if !model.isLoaded {
                    ProgressView()
                } else if model.shelves.isEmpty {
                    ContentUnavailableView("No Build Hosts", systemImage: "desktopcomputer", description: Text("A build host prepares games for your devices. Once you add one, its games appear here."))
                } else {
                    List(model.shelves) { shelf in
                        Section {
                            if !shelf.hasCatalog {
                                Text("Waiting for this host to share its games.")
                                    .foregroundStyle(.secondary)
                            } else if shelf.games.isEmpty {
                                Text("Every game on this host is already in your library.")
                                    .foregroundStyle(.secondary)
                            }
                            ForEach(shelf.games, id: \.title) { game in
                                NavigationLink(game.name, value: InstallPlan(game: game, host: shelf.host.id))
                            }
                        } header: {
                            HostHeader(host: shelf.host)
                        }
                    }
                }
            }
            .navigationTitle("Add Game")
            .toolbarTitleDisplayMode(.inline)
            .navigationDestination(for: InstallPlan.self) { plan in
                InstallPlanView(plan: plan, hostName: model.shelves.first { $0.id == plan.host }?.host.name) { plan in
                    if await model.add(plan) { dismiss() }
                }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
            .task { await model.follow() }
            .failureAlert($model.failure)
        }
    }
}

private struct HostHeader: View {
    let host: BuildHost

    var body: some View {
        HStack {
            Text(host.name)
            if host.status == nil {
                Text("Offline")
                    .foregroundStyle(.secondary)
            }
        }
    }
}

struct InstallPlanView: View {
    @State private var plan: InstallPlan
    let hostName: String?
    let confirm: (InstallPlan) async -> Void
    @State private var isWorking = false

    init(plan: InstallPlan, hostName: String?, confirm: @escaping (InstallPlan) async -> Void) {
        _plan = State(initialValue: plan)
        self.hostName = hostName
        self.confirm = confirm
    }

    var body: some View {
        Form {
            InstallPlanFields(plan: $plan)
            Section {
                if let hostName {
                    LabeledContent("Build Host", value: hostName)
                }
                LabeledContent("Install On", value: String(localized: "This Device"))
            } footer: {
                Text("The build host prepares the game, then this device downloads it. You can keep using Potoo meanwhile.")
            }
        }
        .formStyle(.grouped)
        .navigationTitle(plan.game.name)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Install") {
                    isWorking = true
                    Task {
                        await confirm(plan)
                        isWorking = false
                    }
                }
                .disabled(isWorking)
            }
        }
    }
}

struct InstallPlanFields: View {
    @Binding var plan: InstallPlan

    var body: some View {
        if plan.game.versions.count > 1 {
            Section {
                Picker("Version", selection: $plan.version) {
                    ForEach(plan.game.versions.reversed(), id: \.self) { version in
                        Text(version.label).tag(Optional(version))
                    }
                }
            }
        }
        if !plan.game.dlc.isEmpty {
            Section("Add-ons") {
                ForEach(plan.game.dlc, id: \.digest) { content in
                    Toggle(content.name, isOn: Binding(
                        get: { plan.addOns.contains(content.digest) },
                        set: { isOn in
                            if isOn { plan.addOns.insert(content.digest) } else { plan.addOns.remove(content.digest) }
                        }
                    ))
                }
            }
        }
    }
}
