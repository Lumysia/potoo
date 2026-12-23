import PotooAppModel
import PotooInterface
import SwiftUI

struct AddGameView: View {
    @State private var model: AddGameModel
    @State private var hosts: BuildHostsModel?
    @Environment(\.dismiss) private var dismiss

    /// `hosts` is how a person adds and manages the build hosts the games come from; without an
    /// online identity there is none.
    init(model: AddGameModel, hosts: BuildHostsModel?) {
        _model = State(initialValue: model)
        _hosts = State(initialValue: hosts)
    }

    var body: some View {
        NavigationStack {
            Group {
                if !model.isLoaded {
                    ProgressView()
                } else if model.shelves.isEmpty {
                    ContentUnavailableView {
                        Label("No Build Hosts", systemImage: "desktopcomputer")
                    } description: {
                        if hosts == nil {
                            Text("Set up an online identity in Me to add a build host.")
                        } else {
                            Text("Games from your build hosts appear here.")
                        }
                    } actions: {
                        if let hosts {
                            PageLink("Add Build Host") { AddBuildHostView(model: hosts) }
                                .buttonStyle(.borderedProminent)
                        }
                    }
                } else {
                    SettingsForm {
                        ForEach(model.shelves) { shelf in
                            Section {
                                if !shelf.hasCatalog {
                                    Text("Waiting for this host to share its games.")
                                        .foregroundStyle(.secondary)
                                } else if shelf.games.isEmpty {
                                    Text("This host has no games yet.")
                                        .foregroundStyle(.secondary)
                                }
                                ForEach(shelf.games, id: \.title) { game in
                                    if model.owned.contains(game.title) {
                                        LabeledContent(game.name.resolved()) { Text("In Library") }
                                    } else {
                                        PageLink {
                                            installPage(InstallPlan(game: game, host: shelf.host.id))
                                        } label: {
                                            Text(game.name.resolved())
                                        }
                                    }
                                }
                            } header: {
                                HostHeader(host: shelf.host)
                            }
                        }
                    }
                }
            }
            .navigationTitle("Add Game")
            .toolbarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                if let hosts {
                    ToolbarItem(placement: .primaryAction) {
                        PageLink(isInBar: true) {
                            BuildHostsView(model: hosts)
                        } label: {
                            Label("Build Hosts", systemImage: "desktopcomputer")
                        }
                    }
                }
            }
            .pageLinks()
            .task { await model.follow() }
            .failureAlert($model.failure)
        }
    }

    @ViewBuilder
    private func installPage(_ plan: InstallPlan) -> some View {
        let sources = model.sources(of: plan.game.title, first: plan.host)
        if !sources.isEmpty {
            InstallPlanView(sources: sources) { plan in
                if await model.add(plan) { dismiss() }
            }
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
    let sources: [GameSource]
    @State private var plan: InstallPlan
    let confirm: (InstallPlan) async -> Void

    init(sources: [GameSource], confirm: @escaping (InstallPlan) async -> Void) {
        self.sources = sources
        _plan = State(initialValue: sources[0].plan)
        self.confirm = confirm
    }

    var body: some View {
        SettingsForm {
            Section {
                if sources.count > 1 {
                    Picker("Build Host", selection: host) {
                        ForEach(sources) { source in
                            Text(label(of: source)).tag(source.id)
                        }
                    }
                } else {
                    LabeledContent("Build Host", value: sources[0].host.name)
                }
                LabeledContent("Install On", value: String(localized: "This Device"))
            }
            InstallPlanFields(plan: $plan)
        }
        .navigationTitle(plan.game.name.resolved())
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                AsyncButton("Install") { await confirm(plan) }
                    .defaultButton()
            }
        }
    }

    private var host: Binding<PersonID> {
        Binding {
            plan.host
        } set: { id in
            if let source = sources.first(where: { $0.id == id }) { plan = source.plan }
        }
    }

    private func label(of source: GameSource) -> String {
        guard let version = source.game.versions.last else { return source.host.name }
        return String(localized: "\(source.host.name) · \(version.shown)")
    }
}

struct InstallPlanFields: View {
    @Binding var plan: InstallPlan

    var body: some View {
        if plan.game.versions.count > 1 {
            Section {
                Picker("Version", selection: $plan.version) {
                    ForEach(plan.game.versions.reversed(), id: \.self) { version in
                        Text(version.shown).tag(Optional(version))
                    }
                }
                .controllerPicker($plan.version, options: plan.game.versions.reversed().map(Optional.some), title: Text("Version")) { Text($0?.shown ?? "") }
            }
        }
        if !plan.game.dlc.isEmpty {
            Section("Add-ons") {
                ForEach(plan.game.dlc, id: \.digest) { content in
                    Toggle(content.name.resolved(), isOn: Binding(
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
