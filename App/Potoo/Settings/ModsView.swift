import PotooAppModel
import PotooInterface
import SwiftUI
import UniformTypeIdentifiers

/// A game's mods: one switch each. A mod is a folder or archive the player adds, laid out the
/// way mods for the console are shared.
struct ModsView: View {
    @State private var model: ModsModel
    @State private var isChoosing = false
    @State private var confirming: WorkshopItem?

    init(model: ModsModel) {
        _model = State(initialValue: model)
    }

    var body: some View {
        SettingsForm {
            if !model.items.isEmpty {
                Section {
                    ForEach(model.items, id: \.entry.id) { item in
                        row(item)
                    }
                } footer: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("A mod that replaces game files takes effect the next time the game starts. One that changes the game’s code is sent to your build host, which prepares the game again. Two mods that replace the same file can’t be on together.")
                        if model.build == nil {
                            Text("Mods can be turned on once this game is on this device.")
                        }
                    }
                }
            }
        }
        .overlay {
            if model.isAdding {
                ProgressView("Adding…")
            } else if model.items.isEmpty {
                ContentUnavailableView {
                    Label("No Mods", systemImage: "puzzlepiece.extension")
                } description: {
                    Text("Add a mod’s folder or its .zip file. Mods made for the console or an emulator work as they are.")
                } actions: {
                    Button("Add Mod…") { isChoosing = true }
                }
            }
        }
        .navigationTitle("Mods")
        .toolbar {
            ToolbarItemGroup {
                Button("Add Mod…", systemImage: "plus") { isChoosing = true }
                    .disabled(model.isAdding)
                #if os(macOS)
                Button("Show in Finder", systemImage: "folder") {
                    try? FileManager.default.createDirectory(at: model.folder, withIntermediateDirectories: true)
                    NSWorkspace.shared.open(model.folder)
                }
                #endif
            }
        }
        .fileImporter(isPresented: $isChoosing, allowedContentTypes: Self.pickable) { result in
            guard case .success(let source) = result else { return }
            Task {
                let opened = source.startAccessingSecurityScopedResource()
                await model.add(from: source)
                if opened { source.stopAccessingSecurityScopedResource() }
            }
        }
        .confirmationDialog(
            "Prepare the Game Again with This Mod?",
            isPresented: Binding(get: { confirming != nil }, set: { if !$0 { confirming = nil } }),
            titleVisibility: .visible,
            presenting: confirming
        ) { item in
            AsyncButton("Send to Build Host and Prepare") { await model.setEnabled(true, item) }
        } message: { _ in
            Text("This mod changes the game’s code, so its patch files go to your build host and the game is prepared again. Only use mods from people you trust.")
        }
        .refreshable { await model.reload() }
        .task { await model.follow() }
        .followsGlass()
        .failureAlert($model.failure)
    }

    private static let pickable: [UTType] = [.folder, .zip] + ["ips", "pchtxt"].compactMap { UTType(filenameExtension: $0) }

    private func row(_ item: WorkshopItem) -> some View {
        Toggle(isOn: Binding(get: { model.isEnabled(item) }, set: { isOn in
            if isOn, model.needsRebuild(item) {
                confirming = item
            } else {
                Task { await model.setEnabled(isOn, item) }
            }
        })) {
            Text(verbatim: item.entry.name.resolved(for: Locale.preferredLanguages))
            if let problem = item.problem {
                Text(problem.message)
            } else if !model.fits(item) {
                Text("Made for another version of this game")
            } else {
                Text(verbatim: model.kinds(of: item).map { $0.name.resolved(for: Locale.preferredLanguages) }.formatted(.list(type: .and, width: .narrow)))
            }
        }
        .disabled(model.build == nil || item.problem != nil || !item.ready || (!model.fits(item) && !model.isEnabled(item)))
        .rowActions {
            if item.subscribed {
                AsyncButton("Delete", systemImage: "trash", role: .destructive) { await model.remove(item) }
            } else {
                AsyncButton("Get", systemImage: "arrow.down.circle") { await model.subscribe(item) }
            }
        }
    }
}
