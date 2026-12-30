#if os(macOS)
import PotooUpdates
import SwiftUI

struct UpdatesSettings: View {
    let updates: AppUpdates?

    var body: some View {
        SettingsForm { UpdatesSections(updates: updates) }
            .navigationTitle("Updates")
    }
}

struct UpdatesSections: View {
    let updates: AppUpdates?

    var body: some View {
        if let updates {
            Section {
                LabeledContent("Version") { Text(verbatim: Self.version) }
                LabeledContent("Last Checked") {
                    if let date = updates.lastCheck {
                        Text(date, format: .relative(presentation: .named))
                    } else {
                        Text("Never")
                    }
                }
                Button("Check for Updates…") { updates.check() }
                    .controllerFocus { updates.check() }
                    .disabled(!updates.canCheck)
            }
            Section {
                Toggle("Check for Updates Automatically", isOn: Binding(get: { updates.checksByItself }, set: { updates.setChecksByItself($0) }))
                Toggle("Install Updates Automatically", isOn: Binding(get: { updates.installsByItself }, set: { updates.setInstallsByItself($0) }))
                    .disabled(!updates.checksByItself)
            }
        } else {
            Section {
                LabeledContent("Version") { Text(verbatim: Self.version) }
            } footer: {
                if UpdateOffer.running == .signedAgain {
                    Text("\(Bundle.main.displayName) can’t update itself, because this copy was signed again with an Apple developer account. To update, sign the new version the same way.")
                }
            }
        }
    }

    private static let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
}
#endif
