import PotooAppModel
import PotooInterface
import SwiftUI
import UniformTypeIdentifiers

struct SavesView: View {
    @State private var model: SavesModel
    @State private var restoring: SaveSnapshot?
    @State private var deleting: SaveSnapshot?
    @State private var exporting: SaveSnapshot?
    @State private var isChoosingImport = false
    @Environment(AppModel.self) private var app

    init(model: SavesModel) {
        _model = State(initialValue: model)
    }

    var body: some View {
        SettingsForm {
            ForEach(model.saves) { save in
                SaveSections(save: save, isOnly: model.saves.count == 1, thisDevice: model.thisDevice, sync: app.saveSync, holder: model.holder, restore: { restoring = $0 }, delete: { deleting = $0 }, export: { exporting = $0 })
            }
            Section {
                SaveExportButton(title: "Export Save…", export: app.export(.game(model.title), name: gameName), failure: $model.failure)
                    .disabled(!model.saves.contains { $0.standing?.local != nil })
                Button("Import Save…", systemImage: "square.and.arrow.down") { isChoosingImport = true }
                #if os(macOS)
                Button("Show Import Folder", systemImage: "folder", action: showImportFolder)
                    .controllerFocus(action: showImportFolder)
                #endif
            } header: {
                Text("Export and Import")
            } footer: {
                VStack(alignment: .leading, spacing: 6) {
                    #if os(macOS)
                    Text("To import a save from another app or emulator, choose Import Save, drop it here, or put it in the Import folder.")
                    #else
                    Text("To import a save from another app or emulator, choose Import Save, share it to Potoo, or put it in the Potoo › Import folder in the Files app.")
                    #endif
                    if app.saveSync?.syncedPlaceName != nil {
                        Text("If your other devices already have a save, Potoo may ask once which one to keep.")
                    }
                }
            }
        }
        .navigationTitle("Saves")
        .fileImporter(isPresented: $isChoosingImport, allowedContentTypes: [.folder, .zip], allowsMultipleSelection: true) { result in
            guard case .success(let urls) = result else { return }
            Task { await app.saveImport.bring(urls, for: model.title) }
        }
        .dropDestination(for: URL.self) { urls, _ in
            Task { await app.saveImport.bring(urls, for: model.title) }
            return !urls.isEmpty
        }
        .savesExporter(exporting.map { app.export(.backup($0), name: name(of: $0)) }, failure: $model.failure) { exporting = nil }
        .task { await model.follow() }
        .failureAlert($model.failure)
        .question($restoring) { backup in
            ChoiceList(id: "restore-\(backup.location)", title: Text("Put Back This Save?"), message: Text("The save on this device is kept as a backup first."), choices: [
                Choice(id: "restore", title: Text("Restore")) { Task { await model.restore(backup) } },
            ])
        }
        .question($deleting) { backup in
            ChoiceList(id: "delete-\(backup.location)", title: Text("Delete This Backup?"), message: Text("You can’t undo this."), choices: [
                Choice(id: "delete", title: Text("Delete"), role: .destructive) { Task { await model.delete(backup) } },
            ])
        }
    }

    private var gameName: String {
        app.library.games.first { $0.id == model.title }?.name ?? String(localized: "Save Data")
    }

    private func name(of backup: SaveSnapshot) -> String {
        "\(gameName) \(backup.taken.formatted(.iso8601.year().month().day()))"
    }

    #if os(macOS)
    private func showImportFolder() {
        try? FileManager.default.createDirectory(at: app.saveImport.folder, withIntermediateDirectories: true)
        NSWorkspace.shared.activateFileViewerSelecting([app.saveImport.folder])
    }
    #endif
}

private struct SaveSections: View {
    let save: SavesModel.Save
    let isOnly: Bool
    let thisDevice: DeviceRef
    let sync: SaveSyncModel?
    let holder: (SaveLineageEntry?) -> LaunchPrompts.Holder
    let restore: (SaveSnapshot) -> Void
    let delete: (SaveSnapshot) -> Void
    let export: (SaveSnapshot) -> Void

    var body: some View {
        if save.isLoading || save.standing != nil {
            Section {
                if let standing = save.standing {
                    SaveStandingRows(standing: standing, sync: sync, holder: holder)
                } else {
                    SaveLoadingRow()
                }
            } header: {
                if !isOnly { Text(save.part.kind == .device ? "Shared Save" : "Your Save") }
            } footer: {
                if save.part.kind == .device { Text("Everyone who plays on this device shares this save.") }
            }
        }
        if save.isLoading {
            Section("Latest Save") {
                SaveCopyLoadingRow(title: Text("This Device"))
                if let place = sync?.syncedPlaceName { SaveCopyLoadingRow(title: Text(verbatim: place)) }
            }
        } else if let standing = save.standing {
            Section("Latest Save") {
                SaveCopyRow(title: Text("This Device"), version: standing.local, thisDevice: thisDevice)
                if standing.cloud != nil {
                    SaveCopyRow(title: Text(verbatim: (sync?.choice).placeName), version: standing.cloudCopy, thisDevice: thisDevice, isDamaged: standing.isCloudDamaged)
                }
                #if os(macOS)
                if let folder = standing.folder {
                    LabeledContent("Folder") {
                        Text(verbatim: folder.abbreviatedPath)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .help(Text(verbatim: folder.path))
                    }
                    Button("Show in Finder", systemImage: "folder") { NSWorkspace.shared.activateFileViewerSelecting([folder]) }
                        .controllerFocus { NSWorkspace.shared.activateFileViewerSelecting([folder]) }
                }
                #endif
            }
        }
        Section {
            if save.isLoading {
                ProgressView()
            } else if save.backups.isEmpty {
                Text("No Backups Yet")
                    .foregroundStyle(.secondary)
            }
            ForEach(save.backups, id: \.location) { backup in
                BackupRow(backup: backup, restore: { restore(backup) }, delete: { delete(backup) }, export: { export(backup) })
            }
        } header: {
            Text("Backups")
        } footer: {
            Text("Potoo keeps a backup after each session and whenever a save is replaced. Putting one back keeps the save it replaces as a backup first.")
        }
    }
}

struct SaveStandingRows: View {
    let standing: SaveStanding
    let sync: SaveSyncModel?
    let holder: (SaveLineageEntry?) -> LaunchPrompts.Holder

    var body: some View {
        let place = (sync?.choice).placeName, summary = standing.summary(sync, holder: holder)
        SaveStandingRow(symbol: summary.symbol, title: summary.title, message: summary.message, isWarning: summary.isWarning)
        ForEach(standing.leftOpen, id: \.id) { save in
            SaveStandingRow(symbol: "clock", title: "Another Save Hasn’t Arrived Yet", message: SaveLineageEntry?.some(save).missingMessage(holder: holder(save), in: place))
        }
        if standing.isUnknownSaveLeftOpen {
            SaveStandingRow(symbol: "clock", title: "Another Save Hasn’t Arrived Yet", message: SaveLineageEntry?.none.missingMessage(holder: holder(nil), in: place))
        }
    }
}

private struct SaveStandingRow: View {
    let symbol: String
    let title: LocalizedStringResource
    let message: LocalizedStringResource
    var isWarning = false

    var body: some View {
        Label {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.headline)
                Text(message).font(.subheadline).foregroundStyle(.secondary)
            }
        } icon: {
            Image(systemName: symbol)
                .foregroundStyle(isWarning ? AnyShapeStyle(Theme.warning) : AnyShapeStyle(.secondary))
        }
    }
}

struct SaveLoadingRow: View {
    var body: some View {
        Label {
            Text("Loading").font(.headline)
        } icon: {
            ProgressView()
        }
    }
}

struct SaveCopyLoadingRow: View {
    let title: Text

    var body: some View {
        LabeledContent { ProgressView() } label: { title }
    }
}

struct SaveCopyRow: View {
    let title: Text
    let version: SaveVersion?
    let thisDevice: DeviceRef
    var isDamaged = false

    var body: some View {
        LabeledContent {
            if isDamaged {
                Text("Can’t Be Read")
            } else if let version {
                Text(version.modified, format: .dateTime.month().day().hour().minute())
            } else {
                Text("No Save")
            }
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                title
                if let device = version?.device {
                    Text(device == thisDevice ? "From This Device" : "From Another Device")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }
}

private struct BackupRow: View {
    let backup: SaveSnapshot
    let restore: () -> Void
    let delete: () -> Void
    let export: () -> Void

    var body: some View {
        LabeledContent {
            Button("Restore", action: restore)
                .buttonStyle(.borderless)
                .controllerFocus(action: restore)
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(backup.taken, format: .dateTime.month().day().hour().minute())
                Text(backup.commit == 0 ? "Kept When Replaced" : "After a Session")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .rowActions(title: Text(backup.taken, format: .dateTime.month().day().hour().minute()), [
            Choice(id: "restore", title: Text("Restore"), systemImage: "clock.arrow.circlepath", perform: restore),
            Choice(id: "export", title: Text("Export…"), systemImage: "square.and.arrow.up", perform: export),
            Choice(id: "delete", title: Text("Delete"), systemImage: "trash", role: .destructive, perform: delete),
        ])
    }
}

private extension SaveStanding {
    struct Summary {
        var symbol: String
        var title: LocalizedStringResource
        var message: LocalizedStringResource
        var isWarning = false
    }

    func summary(_ sync: SaveSyncModel?, holder: (SaveLineageEntry?) -> LaunchPrompts.Holder) -> Summary {
        let place = (sync?.choice).placeName, isFolder = sync?.choice != .iCloud
        switch check {
        case .ask(let question):
            return Summary(symbol: "exclamationmark.triangle.fill", title: question.title(in: place), message: question.message(holder: holder(question.awaited), in: place), isWarning: true)
        case .ready(let decision):
            guard cloud != nil else {
                return Summary(symbol: "internaldrive", title: "Saves Stay on This Device", message: sync?.whyNothingSyncs ?? "This player keeps saves on this device only, so nothing syncs.")
            }
            switch (local, cloudCopy) {
            case (nil, nil):
                return Summary(symbol: isFolder ? "folder" : "icloud", title: "No Save Yet", message: "Your save appears here after you play.")
            case (let mine?, let theirs?) where mine.digest == theirs.digest:
                return Summary(symbol: isFolder ? "checkmark.circle" : "checkmark.icloud", title: "Up to Date", message: "This device and \(place) have the same save.")
            default:
                switch (decision.choice, cloudCopy) {
                case (.cloud, _):
                    return Summary(symbol: isFolder ? "arrow.down.circle" : "icloud.and.arrow.down", title: "\(place) Is Ahead", message: "\(place) has newer progress. This device takes it when you play.")
                case (_, nil):
                    return Summary(symbol: isFolder ? "arrow.up.circle" : "icloud.and.arrow.up", title: "Not in \(place) Yet", message: "This device’s save goes to \(place) once you play.")
                default:
                    return Summary(symbol: isFolder ? "arrow.up.circle" : "icloud.and.arrow.up", title: "This Device Is Ahead", message: "\(place) takes this device’s save once you play.")
                }
            }
        }
    }
}
