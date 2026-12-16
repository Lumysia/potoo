import PotooAppModel
import PotooInterface
import SwiftUI

/// A game's cheats: one switch each. The list comes from a public collection this device
/// fetches itself.
struct CheatsView: View {
    @State private var model: CheatsModel

    init(model: CheatsModel) {
        _model = State(initialValue: model)
    }

    var body: some View {
        SettingsForm {
            if let list = model.list, !list.cheats.isEmpty {
                Section {
                    ForEach(list.cheats) { cheat in
                        Toggle(isOn: Binding(get: { cheat.isOn }, set: { on in Task { await model.turn(cheat, on: on) } })) {
                            Text(verbatim: cheat.name)
                        }
                    }
                } footer: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Cheats come from a community collection and can break a game or its save data. A game you’re playing follows a change within a moment.")
                        if let checked = list.checked {
                            Text("Checked \(checked, format: .relative(presentation: .named))")
                        }
                    }
                }
            }
        }
        .overlay {
            if model.list?.cheats.isEmpty ?? true {
                if model.isFetching || model.list == nil {
                    ProgressView()
                } else {
                    ContentUnavailableView("No Cheats", systemImage: "wand.and.stars", description: Text("The collection has no cheats for this version of the game."))
                }
            }
        }
        .navigationTitle("Cheats")
        .toolbar {
            ToolbarItem {
                AsyncButton("Check Again", systemImage: "arrow.clockwise") { await model.refresh() }
                    .disabled(model.isFetching)
            }
        }
        .refreshable { await model.refresh() }
        .task { await model.load() }
        .followsGlass()
        .failureAlert($model.failure)
    }
}
