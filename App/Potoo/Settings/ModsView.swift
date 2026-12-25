import BurrowCore
import PotooAppModel
import PotooBurrow
import PotooInterface
import SwiftUI
import UniformTypeIdentifiers

struct ModsView: View {
    @State private var model: ModsModel
    @State private var isChoosing = false
    @State private var confirming: WorkshopItem?
    @State private var sharing: WorkshopItem?
    @Environment(AppModel.self) private var app

    init(model: ModsModel) {
        _model = State(initialValue: model)
    }

    var body: some View {
        SettingsForm {
            if !onDevice.isEmpty {
                Section {
                    ForEach(onDevice, id: \.entry.id) { item in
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
            if !offered.isEmpty {
                Section("Shared with You") {
                    ForEach(offered, id: \.entry.id) { item in
                        offer(item)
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
                    .neutralTint()
                #if os(macOS)
                Button("Show in Finder", systemImage: "folder", action: showFolder)
                    .controllerFocus(isInBar: true, action: showFolder)
                    .neutralTint()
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
        .confirmsModRebuild($confirming, model: model)
        .presentsSheet(item: $sharing) { item in
            ModShareSheet(model: model, item: item)
        }
        .refreshable { await model.reload() }
        .task { await model.follow() }
        .followsGlass()
        .failureAlert($model.failure)
    }

    #if os(macOS)
    private func showFolder() {
        try? FileManager.default.createDirectory(at: model.folder, withIntermediateDirectories: true)
        NSWorkspace.shared.open(model.folder)
    }
    #endif

    private static let pickable: [UTType] = [.folder, .zip] + ["ips", "pchtxt"].compactMap { UTType(filenameExtension: $0) }

    private func row(_ item: WorkshopItem) -> some View {
        ModToggle(model: model, item: item) { confirming = $0 }
            .rowActions(title: Text(verbatim: item.entry.name.resolved(for: Locale.preferredLanguages)), actions(for: item))
    }

    private func actions(for item: WorkshopItem) -> [Choice] {
        let delete = Choice(id: "delete", title: Text("Delete"), systemImage: "trash", role: .destructive) { Task { await model.remove(item) } }
        guard model.canShare else { return [delete] }
        return [Choice(id: "share", title: Text("Share…"), systemImage: "square.and.arrow.up") { sharing = item }, delete]
    }

    private var onDevice: [WorkshopItem] { model.items.filter(\.onDevice) }
    private var offered: [WorkshopItem] { model.items.filter { !$0.onDevice } }

    private func offer(_ item: WorkshopItem) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: item.entry.name.resolved(for: Locale.preferredLanguages))
                if let sender = sender(of: item) {
                    Text("From \(sender)")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                } else {
                    Text("From your other device")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer()
            if model.isFetching(item) {
                ProgressView()
            } else {
                AsyncButton("Get") { await model.subscribe(item) }
                    .secondaryButton()
            }
        }
        .controllerFocus()
    }

    private func sender(of item: WorkshopItem) -> String? {
        guard let burrow = app.identity.burrow, let author = item.entry.author, author.rawValue != burrow.identity.me.description,
              let person = PersonID(author)
        else { return nil }
        return burrow.friends.directory.name(of: person).text
    }
}

struct ModToggle: View {
    let model: ModsModel
    let item: WorkshopItem
    @Binding var isOn: Bool

    init(model: ModsModel, item: WorkshopItem, isOn: Binding<Bool>) {
        self.model = model
        self.item = item
        _isOn = isOn
    }

    init(model: ModsModel, item: WorkshopItem, confirm: @escaping (WorkshopItem) -> Void) {
        self.init(model: model, item: item, isOn: Binding(get: { model.isEnabled(item) }, set: { isOn in
            if isOn, model.needsRebuild(item) {
                confirm(item)
            } else {
                Task { await model.setEnabled(isOn, item) }
            }
        }))
    }

    var body: some View {
        Toggle(isOn: $isOn) {
            Text(verbatim: item.entry.name.resolved(for: Locale.preferredLanguages))
            if let problem = item.problem {
                Text(problem.message)
            } else if !model.fits(item) {
                Text("Made for another version of this game")
            } else {
                Text(verbatim: model.kinds(of: item).map { $0.name.shown }.formatted(.list(type: .and, width: .narrow)))
            }
        }
        .disabled(model.build == nil || item.problem != nil || (!model.fits(item) && !isOn))
    }
}

extension View {
    func confirmsModRebuild(_ item: Binding<WorkshopItem?>, model: ModsModel) -> some View {
        question(item) { item in
            ChoiceList(id: "rebuild-\(item.entry.id)", title: Text("Prepare the Game Again with This Mod?"), message: Text("This mod changes the game’s code, so its patch files go to your build host and the game is prepared again. Only use mods from people you trust."), choices: [
                Choice(id: "prepare", title: Text("Send to Build Host and Prepare")) { Task { await model.setEnabled(true, item) } },
            ])
        }
    }
}
