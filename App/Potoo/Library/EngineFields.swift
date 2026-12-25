import PotooAppModel
import PotooInterface
import SwiftUI

struct EngineFields: View {
    @Binding var plan: InstallPlan

    var body: some View {
        let options = plan.engineOptions
        if options.count > 1 {
            Section {
                Picker("Engine", selection: $plan.engine) {
                    ForEach(options) { Text(verbatim: $0.label).tag($0.choice) }
                }
                .controllerPicker($plan.engine, options: options.map(\.choice), title: Text("Engine")) { choice in
                    Text(verbatim: options.first { $0.choice == choice }?.label ?? "")
                }
            } footer: {
                Text("What the build host makes this game with. Potoo remembers your choice for this game on this device.")
            }
        } else if let only = options.first {
            Section {
                LabeledContent("Engine", value: only.name)
            }
        } else if let obstacle = plan.obstacle {
            Section {
                Label { Text(obstacle.message) } icon: { Image(systemName: "exclamationmark.triangle") }
                    .foregroundStyle(.secondary)
            }
        }
    }
}
