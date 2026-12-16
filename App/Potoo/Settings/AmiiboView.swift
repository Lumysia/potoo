import PotooAppModel
import PotooInterface
import SwiftUI
import UniformTypeIdentifiers
#if os(macOS)
import AppKit
#endif

/// The player's amiibo and the catalog to add from. With `scan`, choosing one holds it to the
/// running game's reader; without, the page only keeps the collection.
struct AmiiboView: View {
    @State private var model: AmiiboModel
    @State private var isChoosingFile = false
    @Environment(\.isOnGlass) private var isOnGlass
    private let scan: ((StoredAmiibo) async -> Void)?

    init(model: AmiiboModel, scan: ((StoredAmiibo) async -> Void)? = nil) {
        _model = State(initialValue: model)
        self.scan = scan
    }

    var body: some View {
        List {
            sections.listRowBackground(isOnGlass ? Color.clear : nil)
        }
        #if os(macOS)
        .sectionSearch(text: $model.search)
        #else
        .searchable(text: $model.search)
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
        .toolbar {
            ToolbarItemGroup {
                Button("Add from File…", systemImage: "doc.badge.plus") { isChoosingFile = true }
                AsyncButton("Check Again", systemImage: "arrow.clockwise") { await model.refresh() }
                    .disabled(model.isFetching)
                #if os(macOS)
                if let folder = model.collection.first?.file.deletingLastPathComponent() {
                    Button("Show in Finder", systemImage: "folder") { NSWorkspace.shared.open(folder) }
                }
                #endif
            }
        }
        .refreshable { await model.refresh() }
        .task { await model.load() }
        .fileImporter(isPresented: $isChoosingFile, allowedContentTypes: [UTType(filenameExtension: "bin") ?? .data]) { result in
            guard case .success(let file) = result else { return }
            Task {
                let opened = file.startAccessingSecurityScopedResource()
                let added = await model.add(file: file)
                if opened { file.stopAccessingSecurityScopedResource() }
                if let added { await scan?(added) }
            }
        }
        .followsGlass()
        .failureAlert($model.failure)
    }

    @ViewBuilder
    private var sections: some View {
        if model.title == nil, !model.catalog.games.isEmpty {
            Section {
                Picker("Game", selection: Binding(get: { model.picked }, set: { game in Task { await model.pick(game) } })) {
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
            }
        }
        if !model.owned.isEmpty {
            Section("My amiibo") {
                ForEach(model.owned) { amiibo in
                    ownedRow(amiibo)
                        .rowActions {
                            AsyncButton("Remove", systemImage: "trash", role: .destructive) { await model.remove(amiibo) }
                        }
                }
            }
        }
        if !model.forGame.isEmpty {
            Section {
                if let progress = model.generating {
                    ProgressView(value: Double(progress.done), total: Double(progress.total)) {
                        Text("Generating \(progress.done) of \(progress.total)")
                    }
                } else {
                    AsyncButton("Generate All \(model.forGame.count)", systemImage: "sparkles") { await model.generateAllForGame() }
                }
                ForEach(model.forGame) { catalogRow($0) }
            } header: {
                Text("For This Game")
            } footer: {
                generateNote
            }
        }
        if let generated = model.generated, model.generating == nil {
            Section {
            } footer: {
                Text("Generated \(generated) amiibo. They’re in My amiibo.")
            }
        }
        if model.listsNoneForGame {
            Section("For This Game") {
                noneForGame
                    .foregroundStyle(.secondary)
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

    /// In a game the engine has said the game reads amiibo, so an empty list means the database
    /// doesn't know which; anywhere else the game may simply read none.
    private var noneForGame: Text {
        switch (scan != nil, model.gameName) {
        case (true, let name?): Text("The amiibo database doesn’t say which amiibo \(name) reads. Try any amiibo below.")
        case (true, nil): Text("The amiibo database doesn’t say which amiibo this game reads. Try any amiibo below.")
        case (false, let name?): Text("The amiibo database lists no amiibo for \(name). It may not use amiibo.")
        case (false, nil): Text("The amiibo database lists no amiibo for this game. It may not use amiibo.")
        }
    }

    private var generateNote: Text {
        scan == nil
            ? Text("Generate makes the amiibo on this device and adds it to My amiibo.")
            : Text("Generate makes the amiibo on this device and holds it to the game.")
    }

    @ViewBuilder
    private func ownedRow(_ amiibo: StoredAmiibo) -> some View {
        if let scan {
            AsyncButton {
                await model.used(amiibo)
                await scan(amiibo)
            } label: {
                AmiiboRow(name: amiibo.name, series: amiibo.figure?.series ?? "", picture: amiibo.figure?.picture)
            }
            .buttonStyle(.plain)
        } else {
            AmiiboRow(name: amiibo.name, series: amiibo.figure?.series ?? "", picture: amiibo.figure?.picture)
        }
    }

    /// A figure the collection doesn't hold yet: Generate makes its amiibo on this device, and
    /// in a game holds it to the reader at once.
    private func catalogRow(_ figure: AmiiboFigure) -> some View {
        HStack {
            AmiiboRow(name: figure.name, series: figure.series, picture: figure.picture)
            AsyncButton("Generate") {
                guard let added = await model.add(figure) else { return }
                await scan?(added)
            }
            .buttonStyle(.bordered)
            .buttonBorderShape(.capsule)
            .controlSize(.small)
        }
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
