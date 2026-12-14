import PotooAppModel
import SwiftUI

struct InstallOptionsView: View {
    @State private var model: InstallOptionsModel
    @State private var isConfirmingRemoval = false
    @Environment(\.dismiss) private var dismiss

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
            if model.canRollBack {
                Section {
                    AsyncButton("Use Previous Version") { await model.rollBack() }
                } footer: {
                    Text("Goes back to the version you played before this update. It’s offered until the new version has started once.")
                }
            }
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
                    Button("Remove from This Device", role: .destructive) { isConfirmingRemoval = true }
                } footer: {
                    Text("Only this device. Your saves stay.")
                }
            }
        }
        .navigationTitle("Version and Storage")
        .task { await model.load() }
        .failureAlert($model.failure)
        .confirmationDialog("Remove This Game from This Device?", isPresented: $isConfirmingRemoval, titleVisibility: .visible) {
            Button("Remove", role: .destructive) {
                Task {
                    if await model.remove() { dismiss() }
                }
            }
        } message: {
            Text("You can install it again any time from your library.")
        }
    }
}
