#if os(macOS)
import PotooInterface
import PotooUpdates
import SwiftUI

struct UpdatesSections: View {
    let updates: AppUpdates?

    var body: some View {
        if let updates {
            Section("Updates") {
                LabeledContent("Version") { Text(verbatim: Self.version) }
                UpdateFrequencyRows(frequency: updates.frequency, last: updates.lastCheck, canCheck: updates.canCheck) {
                    updates.setFrequency($0)
                } check: {
                    updates.check()
                }
                Toggle("Install Updates Automatically", isOn: Binding(get: { updates.installsByItself }, set: { updates.setInstallsByItself($0) }))
                    .disabled(updates.frequency == .manually)
            }
        } else {
            Section {
                LabeledContent("Version") { Text(verbatim: Self.version) }
            } header: {
                Text("Updates")
            } footer: {
                if UpdateOffer.running == .signedAgain {
                    Text("\(Bundle.main.displayName) can’t update itself, because this copy was signed again with an Apple developer account. To update, sign the new version the same way.")
                }
            }
        }
    }

    private static let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
}

/// How often something is looked for, when it last was, and looking now.
struct UpdateFrequencyRows: View {
    let frequency: UpdateFrequency
    let last: Date?
    let canCheck: Bool
    let choose: (UpdateFrequency) -> Void
    let check: () -> Void

    var body: some View {
        Picker("Check for Updates", selection: selection) {
            ForEach(UpdateFrequency.allCases, id: \.self) { label($0).tag($0) }
        }
        .controllerPicker(selection, options: UpdateFrequency.allCases, title: Text("Check for Updates"), label: label)
        LabeledContent("Last Checked") {
            HStack {
                if let last {
                    Text(last, format: .relative(presentation: .named))
                } else {
                    Text("Never")
                }
                Button("Check Now", action: check)
                    .controllerFocus(action: check)
                    .disabled(!canCheck)
            }
        }
    }

    private var selection: Binding<UpdateFrequency> {
        Binding(get: { frequency }, set: choose)
    }

    private func label(_ frequency: UpdateFrequency) -> Text {
        switch frequency {
        case .daily: Text("Daily")
        case .weekly: Text("Weekly")
        case .manually: Text("Manually", comment: "Updates are only looked for when the person asks")
        }
    }
}
#endif
