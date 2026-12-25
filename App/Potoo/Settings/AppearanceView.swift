import PotooAppModel
import SwiftUI

struct AppearanceView: View {
    @Bindable var model: AppearanceModel
    #if os(macOS)
    @Environment(\.openURL) private var openURL
    #endif

    var body: some View {
        SettingsForm {
            #if os(macOS)
            LabeledContent("Accent Color") {
                Button("Change in System Settings…") {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.Appearance-Settings.extension") { openURL(url) }
                }
            }
            #else
            Section("Accent Color") {
                ChoiceGrid(choices: AccentTheme.allCases, chosen: Binding(get: { model.accent }, set: { theme in Task { await model.choose(theme) } }), name: \.name) { theme, _ in
                    Circle().fill(theme.swatch.gradient)
                }
            }
            #endif
        }
        .navigationTitle("Appearance")
        .failureAlert($model.failure)
    }
}
