import PotooAppModel
import PotooInterface
import SwiftUI

/// A game's cheats: one switch each. The list comes from public collections this device fetches
/// itself, each named under it.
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
                        Text("Cheats come from community collections and can break a game or its save data. A game you’re playing follows every change within a moment. Touch and hold a cheat to edit or duplicate it.")
                        if !list.sources.isEmpty {
                            Text("From \(Self.links(to: list.sources))")
                        }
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
                    ContentUnavailableView {
                        Label("No Cheats for This Version", systemImage: "wand.and.stars")
                    } description: {
                        Text(missing)
                    }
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
                .inputLayer()
        }
        .refreshable { await model.refresh() }
        .task { await model.load() }
        .followsGlass()
        .failureAlert($model.failure)
    }

    private var missing: String {
        let other = model.otherVersions.map(\.shown).formatted(.list(type: .and))
        switch (model.installedVersion, model.otherVersions.isEmpty) {
        case (_, true) where model.list?.checked != nil:
            return String(localized: "The collections have no cheats for this game yet.")
        case (let installed?, true):
            return String(localized: "The collections have no cheats for version \(installed.shown) yet.")
        case (nil, true):
            return String(localized: "The collections have no cheats for this version of the game yet.")
        case (let installed?, false):
            return String(localized: "The collections have no cheats for version \(installed.shown) yet. Cheats are made for one version at a time, and they have some for \(other).")
        case (nil, false):
            return String(localized: "The collections have no cheats for this version of the game yet. Cheats are made for one version at a time, and they have some for \(other).")
        }
    }

    private static func links(to sources: [CheatSource]) -> AttributedString {
        var text = AttributedString(sources.map(\.name).formatted(.list(type: .and)))
        for source in sources {
            if let range = text.range(of: source.name) { text[range].link = source.page }
        }
        return text
    }
}

extension CheatsModel.VersionName {
    var shown: String {
        switch (display, number) {
        case (let display?, let number?): String(localized: "\(display) (\(String(number)))")
        case (nil, let number?): String(number)
        default: build?.rawValue ?? ""
        }
    }
}
