import PotooAppModel
import SwiftUI

/// The player's accent colour, a row of swatches as Reminders offers a list's colour. A choice
/// shows at once in every window and follows the player to their other devices.
struct AppearanceView: View {
    @Bindable var model: AppearanceModel

    var body: some View {
        SettingsForm {
            Section {
                ChoiceGrid(choices: AccentTheme.allCases, chosen: Binding(get: { model.accent }, set: { theme in Task { await model.choose(theme) } }), name: \.name) { theme, _ in
                    Circle().fill(theme.swatch.gradient)
                }
            } header: {
                Text("Accent Color")
            } footer: {
                #if os(macOS)
                Text("Default uses the accent color chosen in System Settings. Your choice follows you to every device you play on.")
                #else
                Text("Your choice follows you to every device you play on.")
                #endif
            }
        }
        .navigationTitle("Appearance")
        .failureAlert($model.failure)
    }
}
