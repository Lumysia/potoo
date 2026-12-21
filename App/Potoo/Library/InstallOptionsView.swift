import PotooAppModel
import SwiftUI

struct InstallOptionsView: View {
    @State private var model: InstallOptionsModel
    @State private var confirming: GameConfirmation?
    @Environment(AppModel.self) private var app

    init(model: InstallOptionsModel) {
        _model = State(initialValue: model)
    }

    var body: some View {
        SettingsForm {
            if let plan = Binding($model.plan) {
                InstallPlanFields(plan: plan)
                if model.hasChanges {
                    Section {
                        AsyncButton("Prepare This Version") { await model.apply() }
                    } footer: {
                        Text("Your other devices switch too.")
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
                        AsyncButton("Get from \(other.host.name)") { await model.use(other) }
                    }
                } header: {
                    Text("Source")
                } footer: {
                    Text("Your saves and the shaders already compiled here stay as they are. The version you have now is kept until the new one has started once.")
                }
            }
            if model.canRollBack {
                Section {
                    AsyncButton("Use Previous Version") { await model.rollBack() }
                } footer: {
                    Text("Goes back to the version you played before this update. It’s offered until the new version has started once.")
                }
            }
            GameStorageSections(model: model)
            if model.install?.current != nil {
                Section {
                    Button {
                        Task { await model.verify() }
                    } label: {
                        HStack {
                            Text("Verify Files")
                            if model.isVerifying {
                                Spacer()
                                ProgressView()
                            }
                        }
                    }
                    .disabled(model.isVerifying)
                }
            }
            if let game = app.library.games.first(where: { $0.id == model.title }) {
                Section {
                    Button("Remove from This Device", role: .destructive) { confirming = .remove(game) }
                } footer: {
                    Text("Only this device. Your saves stay.")
                }
            }
        }
        .navigationTitle("Version and Storage")
        .task { await model.load() }
        .failureAlert($model.failure)
        .gameConfirmations($confirming)
    }
}
