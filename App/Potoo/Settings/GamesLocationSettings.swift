#if os(macOS)
import PotooAppModel
import PotooInterface
import SwiftUI

struct GamesLocationSettings: View {
    @Bindable var model: GamesLocationModel
    let players: PlayersModel
    var isInGuide = false
    @State private var choosing = false

    private var moving: GamesMoving? { players.moving }

    var body: some View {
        SettingsForm {
            Section {
                if let location = model.location {
                    LabeledContent("Folder") {
                        Text(verbatim: location.folder.abbreviatedPath)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .help(Text(verbatim: location.folder.path))
                    }
                    if location.presence == .disconnected {
                        Label("Connect “\(location.volumeName)” to play the games kept on it.", systemImage: "externaldrive.badge.exclamationmark")
                            .foregroundStyle(.secondary)
                    } else if let available = location.availableBytes {
                        LabeledContent("Available") { Text(available, format: .byteCount(style: .file)) }
                    }
                    if let failure = model.failure {
                        Label {
                            Text(failure.message)
                        } icon: {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundStyle(Theme.warning)
                        }
                    }
                    HStack {
                        Group {
                            Button("Change…") { choosing = true }
                            if !location.isDefault {
                                Button("Use Default") { Task { await model.choose(nil) } }
                                    .controllerFocus { Task { await model.choose(nil) } }
                            }
                        }
                        .disabled(model.isMoving)
                        if model.isMoving, moving == nil {
                            ProgressView()
                                .controlSize(.small)
                                .accessibilityLabel(Text("Checking the folder…"))
                        }
                        Spacer()
                        if FileManager.default.fileExists(atPath: location.folder.path) {
                            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([location.folder]) }
                                .controllerFocus { NSWorkspace.shared.activateFileViewerSelecting([location.folder]) }
                        }
                    }
                    .disabled(location.presence == .disconnected)
                }
            } header: {
                Text("Games on This Mac")
            } footer: {
                Text("The games you play on this Mac are kept here, and each can take tens of gigabytes. When you choose another folder, Potoo moves them there.")
            }
            if let moving {
                Section {
                    GamesMoveProgress(moving: moving)
                    HStack {
                        Spacer()
                        GamesMoveCancelButton(moving: moving)
                    }
                } header: {
                    GamesMoveTitle(plan: moving.plan)
                } footer: {
                    Text("Games can’t be played until the move is done.")
                }
            }
            if !isInGuide, let app = players.app {
                if let sync = app.saveSync { SaveSyncRows(model: sync) }
                AllSavesSection().environment(app)
            }
            if !isInGuide { RemoveDataSection(players: players) }
        }
        .navigationTitle("Storage")
        .task { await model.follow() }
        .fileImporter(isPresented: $choosing, allowedContentTypes: [.folder]) { result in
            switch result {
            case .success(let folder): Task { await model.choose(folder) }
            case .failure(let error): model.failure = Reason(error)
            }
        }
    }
}
#endif
