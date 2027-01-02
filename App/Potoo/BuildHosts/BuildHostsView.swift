import BurrowCore
import PotooAppModel
import PotooInterface
import SwiftUI

struct BuildHostsSheet: View {
    let model: BuildHostsModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            BuildHostsView(model: model)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { dismiss() }
                            .controllerFocus(isInBar: true) { dismiss() }
                    }
                }
        }
    }
}

struct BuildHostsView: View {
    @Environment(AppModel.self) private var app
    @State private var model: BuildHostsModel
    @State private var renaming: BuildSource?
    @State private var draftName = ""
    @State private var removing: SourceRemoval?
    @State private var isOnTop = false

    init(model: BuildHostsModel) {
        _model = State(initialValue: model)
    }

    var body: some View {
        SettingsForm {
            Section {
                ForEach(model.sources) { source in
                    PageLink {
                        BuildSourcePage(model: model, id: source.id)
                    } label: {
                        SourceRow(source: source)
                    }
                    .rowActions(title: Text(verbatim: source.name), actions(for: source))
                }
                PageLink {
                    AddBuildHostView(model: model)
                } label: {
                    Label("Add Build Host", systemImage: "plus")
                }
            } footer: {
                #if os(iOS)
                if model.sources.contains(where: \.isFolder) {
                    Text("Build folders are in Potoo’s Builds folder in the Files app.")
                }
                #endif
            }
            if !app.gameFiles.endings.isEmpty {
                Section {
                    AddGameFilesButton()
                } footer: {
                    AddGameFilesText()
                }
            }
            #if os(macOS)
            if let thisMac = model.thisMac {
                Section {
                    PageLink {
                        ThisMacHostPage(model: thisMac, console: app.systemFiles())
                            .navigationTitle("This Mac")
                            .task { await model.follow() }
                    } label: {
                        LabeledContent {
                            thisMac.statusText(since: false)
                        } label: {
                            Label("This Mac as a Build Host", systemImage: "hammer")
                        }
                    }
                    .badge(thisMac.people.count(where: { !$0.isAllowed }))
                } footer: {
                    Text("Lets this Mac build games for your devices and the people you allow.")
                }
            }
            #endif
        }
        .busyScope()
        .navigationTitle("Build Hosts")
        .task { await model.follow() }
        .onAppear { isOnTop = true }
        .onDisappear { isOnTop = false }
        .renameHostAlert($renaming, draft: $draftName, model: model)
        .removeSourceDialog($removing, model: model)
        .failureAlert(model.failure, covered: !isOnTop) { model.failure = nil }
        .failureAlert(Binding(get: { isOnTop ? model.problem : nil }, set: { model.problem = $0 }))
        #if os(macOS)
        .failureAlert(Binding(get: { isOnTop ? model.thisMac?.failure : nil }, set: { model.thisMac?.failure = $0 }))
        #endif
    }

    private func actions(for source: BuildSource) -> [Choice] {
        var actions: [Choice] = []
        if source.isPerson {
            actions.append(Choice(id: "rename", title: Text("Rename"), systemImage: "pencil") {
                draftName = source.name
                renaming = source
            })
        }
        actions.append(Choice(id: "remove", title: Text(verbatim: source.removeLabel), systemImage: "trash", role: .destructive) {
            Task { removing = await model.removal(of: source) }
        })
        return actions
    }
}

struct SourceRow: View {
    let source: BuildSource

    var body: some View {
        HStack(spacing: 12) {
            HostRow(name: source.name, detail: source.detail, symbol: source.symbol)
            Spacer(minLength: 8)
            if !source.isAsked {
                Text("\(source.games.count) of Your Games")
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
        }
        .accessibilityElement(children: .combine)
    }
}

struct HostRow: View {
    let name: String
    let detail: String
    var symbol = HostAvatarView.host

    var body: some View {
        HStack(spacing: 12) {
            HostAvatarView(symbol: symbol)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: name)
                Text(verbatim: detail)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

struct HostAvatarView: View {
    static let host = "desktopcomputer"

    var size: CGFloat = 40
    var symbol = host

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: size * 0.5))
            .foregroundStyle(.secondary)
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

extension View {
    func renameHostAlert(_ source: Binding<BuildSource?>, draft: Binding<String>, model: BuildHostsModel) -> some View {
        alert("Rename Build Host", isPresented: Binding(get: { source.wrappedValue != nil }, set: { if !$0 { source.wrappedValue = nil } }), presenting: source.wrappedValue) { source in
            TextField("Name", text: draft)
            Button("Cancel", role: .cancel) {}
            Button("Save") { Task { await model.rename(source.id, to: draft.wrappedValue) } }
        } message: { _ in
            Text("Only you see this name. Leave it empty to use the name the host gives itself.")
        }
        .controllerCancels(while: source.wrappedValue != nil) { source.wrappedValue = nil }
    }

    func removeSourceDialog(_ removal: Binding<SourceRemoval?>, model: BuildHostsModel) -> some View {
        question(removal) { removal in
            var choices: [Choice] = []
            if !removal.moves.isEmpty {
                choices.append(Choice(id: "move", title: Text(verbatim: removal.source.moveAndRemoveLabel), role: .destructive) {
                    Task { await model.remove(removal, moving: true) }
                })
            }
            choices.append(Choice(id: "remove", title: Text(verbatim: removal.source.removeLabel), role: .destructive) {
                Task { await model.remove(removal, moving: false) }
            })
            return ChoiceList(id: "remove-\(removal.source.id)", title: Text(verbatim: removal.source.removeTitle), message: Text(verbatim: removal.message), choices: choices)
        }
    }
}
