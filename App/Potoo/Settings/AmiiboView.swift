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
        .searchable(text: $model.search)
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
            Section("For This Game") {
                ForEach(model.forGame) { catalogRow($0) }
            }
        }
        if !model.others.isEmpty {
            Section(model.title == nil ? "All amiibo" : "More amiibo") {
                ForEach(model.others) { catalogRow($0) }
            }
        }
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

    private func catalogRow(_ figure: AmiiboFigure) -> some View {
        AsyncButton {
            guard let added = await model.add(figure) else { return }
            await scan?(added)
        } label: {
            HStack {
                AmiiboRow(name: figure.name, series: figure.series, picture: figure.picture)
                if scan == nil {
                    Image(systemName: "plus.circle")
                        .foregroundStyle(.tint)
                        .accessibilityLabel("Add")
                }
            }
        }
        .buttonStyle(.plain)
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
                    .foregroundStyle(.tertiary)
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
