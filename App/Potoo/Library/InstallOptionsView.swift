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
        Form {
            if let plan = Binding($model.plan) {
                InstallPlanFields(plan: plan)
                if model.hasChanges {
                    Section {
                        Button("Prepare This Version") { Task { await model.apply() } }
                    } footer: {
                        Text("Your other devices switch to this choice too. The version installed now stays playable until the new one is ready.")
                    }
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
                    Text("Removing frees space on this device only. Your saves, achievements and subscriptions stay.")
                }
            }
        }
        .formStyle(.grouped)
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
