import PotooAppModel
import PotooInterface
import SwiftUI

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
                    .disabled(plan.obstacle != nil)
            }
        }
    }

    private var host: Binding<PersonRef> {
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
        EngineFields(plan: $plan)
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
