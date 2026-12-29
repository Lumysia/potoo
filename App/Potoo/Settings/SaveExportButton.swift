import PotooAppModel
import PotooInterface
import SwiftUI
import UniformTypeIdentifiers

struct SaveExportButton: View {
    let title: LocalizedStringKey
    let export: SavesExport
    @Binding var failure: Reason?
    #if os(macOS)
    @State private var isChoosingPlace = false
    #endif

    var body: some View {
        #if os(macOS)
        Button(title, systemImage: "square.and.arrow.up") { isChoosingPlace = true }
            .controllerFocus { isChoosingPlace = true }
            .savesExporter(isChoosingPlace ? export : nil, failure: $failure) { isChoosingPlace = false }
        #else
        ShareLink(item: SavesFile(export: export) { failure = $0 }, preview: SharePreview(export.name)) {
            Label(title, systemImage: "square.and.arrow.up")
        }
        #endif
    }
}

extension View {
    func savesExporter(_ export: SavesExport?, failure: Binding<Reason?>, done: @escaping () -> Void) -> some View {
        fileExporter(
            isPresented: Binding(get: { export != nil }, set: { if !$0 { done() } }),
            item: export.map { SavesFile(export: $0) { failure.wrappedValue = $0 } },
            contentTypes: [.zip], defaultFilename: export?.name
        ) { _ in }
    }
}

private nonisolated struct SavesFile: Transferable {
    let export: SavesExport
    let failed: @MainActor @Sendable (Reason) -> Void

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: .zip) { file in
            do {
                return SentTransferredFile(try await file.export.write())
            } catch {
                await file.failed(Reason(error))
                throw error
            }
        }
        .suggestedFileName { "\($0.export.name).zip" }
    }
}

struct AllSavesSection: View {
    @Environment(AppModel.self) private var app
    @State private var hasSaves = false
    @State private var isChoosingImport = false
    @State private var failure: Reason?

    var body: some View {
        Section {
            SaveExportButton(title: "Export All Saves…", export: app.export(.everything, name: String(localized: "Potoo Saves")), failure: $failure)
                .disabled(!hasSaves)
            Button("Import Save…", systemImage: "square.and.arrow.down") { isChoosingImport = true }
                .controllerFocus { isChoosingImport = true }
        } header: {
            Text("Saves")
        } footer: {
            Text("Export puts the saves of your games on this device in one file. Import Save reads it back, here or on another device.")
        }
        .task { hasSaves = await app.hasSaves() }
        .failureAlert($failure)
        .fileImporter(isPresented: $isChoosingImport, allowedContentTypes: [.folder, .zip], allowsMultipleSelection: true) { result in
            guard case .success(let urls) = result else { return }
            Task { await app.saveImport.bring(urls) }
        }
    }
}
