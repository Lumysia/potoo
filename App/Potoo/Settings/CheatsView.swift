import PotooAppModel
import PotooInterface
import SwiftUI

/// A game's cheats: one switch each. The list comes from a public collection this device
/// fetches itself.
struct CheatsView: View {
    @State private var model: CheatsModel
    @State private var editing: CheatEditing?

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
                            if cheat.isOwn {
                                Text("Custom")
                            }
                        }
                        .rowActions {
                            Button("Edit", systemImage: "pencil") { editing = CheatEditing(replacing: cheat, draft: CheatDraft(name: cheat.name, code: cheat.code)) }
                            Button("Duplicate", systemImage: "plus.square.on.square") {
                                editing = CheatEditing(replacing: nil, draft: CheatDraft(name: String(localized: "\(cheat.name) Copy"), code: cheat.code))
                            }
                            if cheat.isOwn {
                                AsyncButton("Delete", systemImage: "trash", role: .destructive) { await model.delete(cheat) }
                            }
                        }
                    }
                } footer: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Cheats come from a community collection and can break a game or its save data. A game you’re playing follows a switch within a moment; a new or edited cheat counts from the next time you play. Touch and hold a cheat to edit or duplicate it.")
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
            ToolbarItemGroup {
                Button("New Cheat", systemImage: "plus") { editing = CheatEditing(replacing: nil, draft: CheatDraft()) }
                    .disabled(model.list == nil)
                AsyncButton("Check Again", systemImage: "arrow.clockwise") { await model.refresh() }
                    .disabled(model.isFetching)
            }
        }
        .sheet(item: $editing) { editing in
            CheatEditor(model: model, editing: editing)
        }
        .refreshable { await model.refresh() }
        .task { await model.load() }
        .followsGlass()
        .failureAlert($model.failure)
    }
}
