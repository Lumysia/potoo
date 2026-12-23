import PotooAppModel
import PotooInterface
import SwiftUI
import UniformTypeIdentifiers
#if os(macOS)
import AppKit
#endif

/// The player's amiibo and the catalog to add from. While a game that reads amiibo runs, choosing
/// one holds it to the game's reader; otherwise the page only keeps the collection.
struct AmiiboView: View {
    @State private var model: AmiiboModel
    @State private var isChoosingFile = false
    @Environment(\.isOnGlass) private var isOnGlass

    init(model: AmiiboModel) {
        _model = State(initialValue: model)
    }

    var body: some View {
        List {
            sections.listRowBackground(isOnGlass ? Color.clear : nil)
        }
        #if os(macOS)
        .sectionSearch(text: $model.search) { actions }
        #else
        .searchable(text: $model.search)
        .toolbar { ToolbarItemGroup { actions } }
        #endif
        .overlay {
            if model.owned.isEmpty, model.forGame.isEmpty, model.others.isEmpty {
                if !model.isLoaded || model.isFetching {
                    ProgressView()
                } else if !model.search.isEmpty {
                    ContentUnavailableView.search(text: model.search)
                } else {
                    ContentUnavailableView("No amiibo", systemImage: "dot.radiowaves.left.and.right", description: Text("The amiibo list couldn’t be fetched. You can still add an amiibo file of your own."))
                }
            }
        }
        .navigationTitle("amiibo")
        .refreshable { await model.refresh() }
        .task { await model.load() }
        .fileImporter(isPresented: $isChoosingFile, allowedContentTypes: [UTType(filenameExtension: "bin") ?? .data]) { result in
            guard case .success(let file) = result else { return }
            Task {
                let opened = file.startAccessingSecurityScopedResource()
                await model.add(file: file)
                if opened { file.stopAccessingSecurityScopedResource() }
            }
        }
        .followsGlass()
        .failureAlert($model.failure)
    }

    /// On a Mac they sit in the page's own bar, so a Settings window's toolbar keeps only its tabs.
    @ViewBuilder
    private var actions: some View {
        Button("Add from File…", systemImage: "doc.badge.plus") { isChoosingFile = true }
        AsyncButton("Check Again", systemImage: "arrow.clockwise") { await model.refresh() }
            .controllerFocus(isInBar: true)
            .disabled(model.isFetching)
        #if os(macOS)
        if let folder = model.collection.first?.file.deletingLastPathComponent() {
            Button("Show in Finder", systemImage: "folder") { NSWorkspace.shared.open(folder) }
                .controllerFocus(isInBar: true) { NSWorkspace.shared.open(folder) }
        }
        #endif
    }

    @ViewBuilder
    private var sections: some View {
        if model.title == nil, !model.catalog.games.isEmpty {
            let picked = Binding(get: { model.picked }, set: { game in Task { await model.pick(game) } })
            Section {
                Picker("Game", selection: picked) {
                    Text("All Games").tag(TitleID?.none)
                    if !model.games.mine.isEmpty {
                        Section("Your Games") {
                            ForEach(model.games.mine) { Text(verbatim: $0.name).tag(TitleID?.some($0.id)) }
                        }
                    }
                    Section(model.games.mine.isEmpty ? "Games" : "Other Games") {
                        ForEach(model.games.others) { Text(verbatim: $0.name).tag(TitleID?.some($0.id)) }
                    }
                }
                #if os(iOS)
                .pickerStyle(.navigationLink)
                #endif
                .controllerPicker(picked, options: [TitleID?.none] + (model.games.mine + model.games.others).map { TitleID?.some($0.id) }, title: Text("Game")) { id in
                    let game = (model.games.mine + model.games.others).first { $0.id == id }
                    return game.map { Text(verbatim: $0.name) } ?? Text("All Games")
                }
            }
        }
        if model.canScan, let scanned = model.scanned {
            Section {
                Label("\(scanned.name) is on the game’s reader. Go back to the game to use it.", systemImage: "dot.radiowaves.left.and.right")
            }
        }
        if !model.forGame.isEmpty {
            Section {
                if let progress = model.generating {
                    ProgressView(value: Double(progress.done), total: Double(progress.total)) {
                        Text("Generating \(progress.done) of \(progress.total)")
                    }
                } else if !model.missingForGame.isEmpty {
                    AsyncButton("Generate \(model.missingForGame.count) Missing", systemImage: "sparkles") { await model.generateMissing() }
                        .controllerFocus()
                }
                ForEach(model.forGame) { entry in
                    if let amiibo = entry.owned {
                        ownedRow(amiibo, marked: true)
                    } else {
                        catalogRow(entry.figure)
                    }
                }
            } header: {
                Text("For This Game")
            } footer: {
                forGameNote
            }
        }
        if model.listsNoneForGame {
            Section("For This Game") {
                noneForGame
                    .foregroundStyle(.secondary)
            }
        }
        if !model.owned.isEmpty {
            Section(model.forGame.isEmpty ? "My amiibo" : "My Other amiibo") {
                ForEach(model.owned) { ownedRow($0, marked: false) }
            }
        }
        if !model.others.isEmpty {
            Section {
                ForEach(model.others) { catalogRow($0) }
            } header: {
                Text(model.game == nil ? "All amiibo" : "More amiibo")
            } footer: {
                if model.forGame.isEmpty { generateNote }
            }
        }
    }

    /// While a game runs it has said it reads amiibo, so an empty list means the database
    /// doesn't know which; anywhere else the game may simply read none.
    private var noneForGame: Text {
        switch (model.canScan, model.gameName) {
        case (true, let name?): Text("The amiibo database doesn’t say which amiibo \(name) reads. Try any amiibo below.")
        case (true, nil): Text("The amiibo database doesn’t say which amiibo this game reads. Try any amiibo below.")
        case (false, let name?): Text("The amiibo database lists no amiibo for \(name). It may not use amiibo.")
        case (false, nil): Text("The amiibo database lists no amiibo for this game. It may not use amiibo.")
        }
    }

    private var forGameNote: Text {
        model.missingForGame.isEmpty && model.generating == nil
            ? Text("Every amiibo this game reads is in My amiibo, shared by all your games.")
            : generateNote
    }

    private var generateNote: Text {
        model.canScan
            ? Text("Generate makes the amiibo on this device and holds it to the game.")
            : Text("Generate makes the amiibo on this device and adds it to My amiibo.")
    }

    /// An amiibo of the collection; `marked` shows that it counts for the page's game. While a game
    /// runs, choosing it holds it to the reader.
    private func ownedRow(_ amiibo: StoredAmiibo, marked: Bool) -> some View {
        HStack {
            AmiiboRow(name: amiibo.name, series: amiibo.figure?.series ?? "", picture: amiibo.figure?.picture)
            if model.canScan {
                AsyncButton("Scan") { await model.scan(amiibo) }
                    .buttonStyle(.bordered)
                    .buttonBorderShape(.capsule)
                    .controlSize(.small)
                    .accessibilityLabel(Text("Scan \(amiibo.name)"))
            } else if marked {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(.tint)
                    .accessibilityLabel(Text("In My amiibo"))
            }
        }
        .controllerFocus()
        .rowActions(title: Text(verbatim: amiibo.name), [
            Choice(id: "remove", title: Text("Remove"), systemImage: "trash", role: .destructive) { Task { await model.remove(amiibo) } },
        ])
    }

    /// A figure the collection doesn't hold yet: Generate makes its amiibo on this device, and
    /// while a game runs holds it to the reader at once.
    private func catalogRow(_ figure: AmiiboFigure) -> some View {
        HStack {
            AmiiboRow(name: figure.name, series: figure.series, picture: figure.picture)
            AsyncButton("Generate") { await model.generate(figure) }
                .buttonStyle(.bordered)
                .buttonBorderShape(.capsule)
                .controlSize(.small)
                .accessibilityLabel(Text("Generate \(figure.name)"))
        }
        .controllerFocus()
    }
}

private struct AmiiboRow: View {
    let name: String
    let series: String
    let picture: URL?

    var body: some View {
        HStack(spacing: 12) {
            AsyncImage(url: picture) { image in
                image.resizable().scaledToFit()
            } placeholder: {
                Image(systemName: "figure.stand")
                    .font(.title2)
                    .foregroundStyle(.secondary)
            }
            .frame(width: 44, height: 44)
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: name)
                if !series.isEmpty {
                    Text(verbatim: series)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
        }
        .contentShape(Rectangle())
    }
}
