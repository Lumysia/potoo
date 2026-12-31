import PotooAppModel
import PotooInterface
import SwiftUI

struct InstallOptionsView: View {
    @State private var model: InstallOptionsModel
    @State private var confirming: GameConfirmation?
    @State private var confirmingMod: WorkshopItem?
    @Environment(AppModel.self) private var app

    init(model: InstallOptionsModel) {
        _model = State(initialValue: model)
    }

    var body: some View {
        SettingsForm {
            if let plan = model.plan {
                InstallPlanFields(plan: Binding(get: { model.plan ?? plan }, set: { new in Task { await model.choose(new) } }))
                modsSection
            }
            if let update = model.update {
                Section {
                    AsyncButton("Update") { await model.updateGame() }
                        .controllerFocus()
                } footer: {
                    if let estimate = update.estimate {
                        UpdateNote(estimate: estimate)
                    }
                }
            }
            if !model.otherSources.isEmpty {
                Section {
                    if let source = model.source {
                        LabeledContent("Comes From", value: source.name)
                    } else {
                        LabeledContent("Comes From") { Text("A build host you no longer have") }
                    }
                    ForEach(model.otherSources) { other in
                        AsyncButton {
                            await model.use(other)
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Get from \(other.host.name)")
                                Text(detail(of: other))
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .controllerFocus()
                        .disabled(other.blocker != nil)
                    }
                } header: {
                    Text("Source")
                } footer: {
                    Text("Your saves and the shaders already compiled here stay as they are. The version you have now is kept until the new one has started once.")
                }
            }
            if model.canRollBack {
                Section {
                    if let engine = model.previousBuiltWith { BuiltWithRow(engine: engine) }
                    AsyncButton("Use Previous Version") { await model.rollBack() }
                        .controllerFocus()
                } footer: {
                    Text("Goes back to the version you played before this update. It’s offered until the new version has started once.")
                }
            }
            if let engine = model.builtWith {
                Section {
                    BuiltWithRow(engine: engine)
                    if !model.unavailable.isEmpty {
                        LabeledContent("Not Available", value: model.unavailable.compactMap(name).formatted(.list(type: .and)))
                    }
                }
            }
            GameStorageSections(model: model)
            if model.install?.current != nil {
                Section {
                    Button(action: verify) {
                        HStack {
                            Text("Verify Files")
                            if model.isVerifying {
                                Spacer()
                                ProgressView()
                            }
                        }
                    }
                    .controllerFocus(action: verify)
                    .disabled(model.isVerifying)
                }
            }
            if let game = app.library.games.first(where: { $0.id == model.title }) {
                Section {
                    Button("Remove from This Device", role: .destructive) { confirming = .remove(game) }
                        .controllerFocus { confirming = .remove(game) }
                } footer: {
                    Text("Only this device. Your saves stay.")
                }
            }
        }
        .navigationTitle("Version and Storage")
        .task { await model.follow() }
        .task { await model.mods.follow() }
        .failureAlert($model.failure)
        .failureAlert(Binding(get: { model.mods.failure }, set: { model.mods.failure = $0 }))
        .gameConfirmations($confirming)
        .confirmsModRebuild($confirmingMod, model: model.mods)
    }

    @ViewBuilder
    private var modsSection: some View {
        let mods = model.mods.applied(by: model.plan.flatMap { $0.engine?.engine ?? $0.hostEngine?.id })
        if !mods.isEmpty {
            Section {
                ForEach(mods, id: \.entry.id) { item in
                    ModToggle(model: model.mods, item: item) { confirmingMod = $0 }
                }
            } header: {
                Text("Mods")
            } footer: {
                Text("A mod that replaces game files takes effect the next time the game starts. One that changes the game’s code is sent to your build host when you update the game. Two mods that replace the same file can’t be on together.")
            }
        }
    }

    private func name(_ capability: Capability) -> String? {
        switch capability {
        case .cheats: String(localized: "Cheats")
        case .amiibo: String(localized: "amiibo")
        default: nil
        }
    }

    private func verify() {
        Task { await model.verify() }
    }

    private func detail(of source: InstallOptionsModel.Source) -> String {
        [source.version?.shown, source.blocker.map(reason)].compactMap { $0 }.joined(separator: " · ")
    }

    private func reason(_ blocker: InstallOptionsModel.Blocker) -> String {
        switch blocker {
        case .olderVersion: String(localized: "Older than the version you have")
        case .unknownVersion: String(localized: "Your version isn’t known, so it can’t be compared")
        case .missingAddOns: String(localized: "Doesn’t have all your add-ons")
        }
    }
}

private struct BuiltWithRow: View {
    let engine: InstallOptionsModel.InstalledEngine

    var body: some View {
        LabeledContent("Built With") {
            VStack(alignment: .trailing, spacing: 2) {
                Text(verbatim: "\(engine.name) \(engine.version)")
                if !engine.commit.hasPrefix(engine.version) {
                    Text(verbatim: String(engine.commit.prefix(9)))
                        .font(.caption.monospaced())
                }
            }
        }
    }
}
