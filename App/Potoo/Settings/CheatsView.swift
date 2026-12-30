import PotooAppModel
import PotooInterface
import SwiftUI

struct CheatsView: View {
    @State private var model: CheatsModel
    @State private var editing: CheatEditing?

    init(model: CheatsModel) {
        _model = State(initialValue: model)
    }

    var body: some View {
        SettingsForm(isSearching: model.isSearching) {
            if model.isSearching {
                if !model.found.isEmpty {
                    Section {
                        ForEach(model.found) { row($0) }
                    }
                }
            } else if let list = model.list, !list.cheats.isEmpty {
                if !model.turnedOn.isEmpty {
                    Section("Turned On") {
                        ForEach(model.turnedOn) { row($0) }
                    }
                }
                Section {
                    FoldedRows(rows: list.cheats.folded) { row($0) }
                } footer: {
                    VStack(alignment: .leading, spacing: 4) {
                        if list.hasCollections {
                            Text("Cheats come from community collections and can break a game or its save data. A game you’re playing follows every change within a moment. Touch and hold a cheat to edit or duplicate it.")
                        } else {
                            Text("Cheats can break a game or its save data. A game you’re playing follows every change within a moment. Touch and hold a cheat to edit or duplicate it.")
                        }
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
                } else if model.list?.hasCollections == false {
                    ContentUnavailableView {
                        Label("No Cheats Yet", systemImage: "wand.and.stars")
                    } description: {
                        Text("Add a cheat with its code, and it shows up here.")
                    }
                } else {
                    ContentUnavailableView {
                        Label("No Cheats for This Version", systemImage: "wand.and.stars")
                    } description: {
                        Text(missing)
                    }
                }
            } else if model.isSearching, model.found.isEmpty {
                ContentUnavailableView.search(text: model.searchText)
            }
        }
        .sidebarSearch(text: $model.searchText)
        .navigationTitle("Cheats")
        .toolbar {
            ToolbarItemGroup {
                Button("New Cheat", systemImage: "plus", action: newCheat)
                    .controllerFocus(isInBar: true, action: newCheat)
                    .disabled(model.list == nil)
                    .neutralTint()
                if model.list?.hasCollections ?? true {
                    AsyncButton("Check Again", systemImage: "arrow.clockwise") { await model.refresh() }
                        .controllerFocus(isInBar: true)
                        .disabled(model.isFetching)
                        .neutralTint()
                }
            }
        }
        .presentsSheet(item: $editing) { editing in
            CheatEditor(model: model, editing: editing)
        }
        .refreshable { await model.refresh() }
        .task { await model.load() }
        .followsGlass()
        .failureAlert($model.failure)
    }

    private func row(_ cheat: Cheat) -> some View {
        Toggle(isOn: Binding(get: { cheat.isOn }, set: { on in Task { await model.turn(cheat, on: on) } })) {
            Text(verbatim: cheat.name)
            if cheat.isOwn {
                Text("Custom")
            }
        }
        .rowActions(title: Text(verbatim: cheat.name), actions(for: cheat))
    }

    private func newCheat() {
        editing = CheatEditing(replacing: nil, draft: CheatDraft())
    }

    private func actions(for cheat: Cheat) -> [Choice] {
        var actions = [
            Choice(id: "edit", title: Text("Edit"), systemImage: "pencil") { editing = CheatEditing(replacing: cheat, draft: CheatDraft(name: cheat.name, code: cheat.code)) },
            Choice(id: "duplicate", title: Text("Duplicate"), systemImage: "plus.square.on.square") {
                editing = CheatEditing(replacing: nil, draft: CheatDraft(name: String(localized: "\(cheat.name) Copy"), code: cheat.code))
            },
        ]
        if cheat.isOwn {
            actions.append(Choice(id: "delete", title: Text("Delete"), systemImage: "trash", role: .destructive) { Task { await model.delete(cheat) } })
        }
        return actions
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
