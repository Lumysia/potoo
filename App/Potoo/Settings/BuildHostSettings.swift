#if os(macOS)
import PotooAppModel
import PotooInterface
import ServiceManagement
import SwiftUI

struct BuildHostSettings: View {
    private enum Choice {
        case games, builds
    }

    @State private var model: ThisMacHostModel
    @State private var choosing = false
    @State private var choice = Choice.games
    @Environment(\.openWindow) private var openWindow

    init(model: ThisMacHostModel) {
        _model = State(initialValue: model)
    }

    var body: some View {
        SettingsForm {
            Section {
                Toggle("Use This Mac to Build Games", isOn: Binding(get: { model.isOn }, set: { on in
                    Task { if on { await model.turnOn() } else { await model.turnOff() } }
                }))
                switch model.state {
                case .off:
                    EmptyView()
                case .on(let card):
                    LabeledContent("Name") {
                        if let card { Text(verbatim: card.name) } else { Text("Starting…") }
                    }
                    if let card {
                        LabeledContent("Friend Code") {
                            Text(verbatim: card.friendCode).font(.body.monospaced())
                        }
                        .copyable(card.friendCode, sharing: true)
                    }
                case .needsApproval:
                    Text("Allow Potoo in System Settings › General › Login Items & Extensions so it can build in the background.")
                    Button("Open System Settings") { SMAppService.openSystemSettingsLoginItems() }
                }
            } footer: {
                Text("Keeps building while Potoo is closed. To build for someone else, they add this friend code in Friends, then you allow them in Devices and Hosts.")
            }
            if case .on = model.state {
                Section {
                    Button("Show Jobs and Builds…") { openWindow(id: BuildHostWindow.id) }
                }
            }
            if let folders = model.folders {
                Section {
                    ForEach(folders.games) { folder in
                        GameFolderRow(folder: folder, hostIsOn: model.isOn) {
                            Task { await model.removeGameFolder(folder.folder) }
                        }
                    }
                    Button("Add Folder…") { choose(.games) }
                } header: {
                    Text("Game Folders")
                } footer: {
                    Text("Potoo finds NSP and XCI game files in these folders and their subfolders, however they’re arranged, and matches updates and add-on content to their games. Your files are never moved or changed.")
                }
                Section {
                    LabeledContent("Location") {
                        Text(verbatim: folders.output.abbreviatedPath)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .help(Text(verbatim: folders.output.path))
                    }
                    if !folders.outputConnected {
                        Label("This folder’s drive isn’t connected. Building waits until it is.", systemImage: "externaldrive.badge.exclamationmark")
                            .foregroundStyle(.secondary)
                    } else if let available = folders.outputAvailableBytes {
                        LabeledContent("Available") { Text(available, format: .byteCount(style: .file)) }
                    }
                    HStack {
                        Button("Choose…") { choose(.builds) }
                        if !folders.outputIsDefault {
                            Button("Use Default") { Task { await model.setOutput(nil) } }
                        }
                        Spacer()
                        if FileManager.default.fileExists(atPath: folders.output.path) {
                            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([folders.output]) }
                        }
                    }
                } header: {
                    Text("Builds")
                } footer: {
                    Text("Built games are kept here for your devices to download, and can take tens of gigabytes each. Changing the folder restarts the build host; builds already made stay where they are.")
                }
            }
            if case .on = model.state {
                Section {
                    Toggle("Make Pipeline Archives", isOn: Binding(get: { model.makesPipelineArchives }, set: { on in
                        Task { await model.setMakesPipelineArchives(on) }
                    }))
                } footer: {
                    Text("Compiling takes a long time for big games. With it off, each device builds its own pipelines the first time it plays.")
                }
            }
        }
        .navigationTitle("Build Host")
        .task { await model.follow() }
        .fileImporter(isPresented: $choosing, allowedContentTypes: [.folder], allowsMultipleSelection: choice == .games) { result in
            guard case .success(let folders) = result, let first = folders.first else { return }
            Task {
                switch choice {
                case .games: await model.addGameFolders(folders)
                case .builds: await model.setOutput(first)
                }
            }
        }
        .failureAlert($model.failure)
    }

    private func choose(_ choice: Choice) {
        self.choice = choice
        choosing = true
    }
}

private struct GameFolderRow: View {
    let folder: HostGameFolder
    let hostIsOn: Bool
    let remove: () -> Void

    var body: some View {
        LabeledContent {
            HStack {
                status.foregroundStyle(.secondary)
                Button(role: .destructive, action: remove) {
                    Image(systemName: "minus.circle")
                }
                .buttonStyle(.borderless)
                .help("Remove Folder")
                .accessibilityLabel("Remove Folder")
            }
        } label: {
            Label {
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: folder.folder.lastPathComponent)
                    Text(verbatim: folder.folder.deletingLastPathComponent().abbreviatedPath)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            } icon: {
                Image(systemName: folder.presence == .connected ? "folder" : "folder.badge.questionmark")
            }
        }
        .contextMenu {
            if folder.presence == .connected {
                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([folder.folder]) }
            }
            Button("Remove Folder", role: .destructive, action: remove)
        }
    }

    @ViewBuilder private var status: some View {
        switch folder.presence {
        case .disconnected:
            Text("Not Connected")
        case .missing:
            Text("Not Found")
        case .connected:
            if let found = folder.found {
                if found.pending > 0 {
                    Text("Reading \(found.pending) Files…")
                } else {
                    Text("\(found.games) Games")
                }
            } else if hostIsOn {
                Text("Reading…")
            }
        }
    }
}

private extension URL {
    var abbreviatedPath: String {
        (path as NSString).abbreviatingWithTildeInPath
    }
}
#endif
