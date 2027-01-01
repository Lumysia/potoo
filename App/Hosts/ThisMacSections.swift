#if os(macOS)
import PotooAppModel
import PotooInterface
import ServiceManagement
import SwiftUI

/// Whether this Mac is a build host, and starting and stopping it, as a section of a form.
struct ThisMacService: View {
    private enum Halt {
        case stop, restart
    }

    let model: ThisMacHostModel
    /// Ends the app once its host is removed, for one that is nothing but the host.
    var quit: (() async -> Void)?
    @State private var halting: Halt?
    @State private var isRemoving = false
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Section {
            LabeledContent("Status") { model.statusText(since: true) }
            if model.started != nil {
                LabeledContent("Activity") { model.activityText }
            }
            if let problem = model.problem {
                Label { Text(problem.message) } icon: { Image(systemName: "exclamationmark.triangle") }
                    .foregroundStyle(.secondary)
            }
            if case .needsApproval = model.state {
                Text("Allow \(Bundle.main.displayName) in System Settings › General › Login Items & Extensions so it can build in the background.")
                Button("Open System Settings", action: openLoginItems)
                    .controllerFocus(action: openLoginItems)
            }
            HStack {
                if model.isOn {
                    AsyncButton("Restart") { await halt(.restart) }
                        .controllerFocus()
                    AsyncButton("Stop") { await halt(.stop) }
                        .controllerFocus()
                } else {
                    AsyncButton("Start") { await model.turnOn() }
                        .controllerFocus(isDefault: true)
                }
                if model.isSetUp {
                    Button("Remove…", role: .destructive, action: askToRemove)
                        .controllerFocus(action: askToRemove)
                }
                Spacer()
                if model.isOn {
                    Button("Show Jobs and Builds…", action: showJobs)
                        .controllerFocus(action: showJobs)
                }
            }
        } header: {
            Text("Background Service")
        } footer: {
            Text("Runs while \(Bundle.main.displayName) is closed and starts when you log in, until you stop it.")
        }
        .question($halting, question)
        .presentsSheet(isPresented: $isRemoving) { RemoveHostSheet(model: model, quit: quit) }
    }

    private func question(_ halt: Halt) -> ChoiceList {
        switch halt {
        case .stop:
            ChoiceList(id: "stop", title: Text("Stop the Build Host?"), message: Text("\(model.unfinished.count) jobs aren’t finished. They start again when you start the build host."), choices: [
                Choice(id: "stop", title: Text("Stop"), role: .destructive) { Task { await model.turnOff() } },
            ], startsOnCancel: true)
        case .restart:
            ChoiceList(id: "restart", title: Text("Restart the Build Host?"), message: Text("\(model.unfinished.count) jobs aren’t finished. They start again when the build host is back."), choices: [
                Choice(id: "restart", title: Text("Restart")) { Task { await model.restart() } },
            ])
        }
    }

    private func halt(_ halt: Halt) async {
        guard model.unfinished.isEmpty else {
            halting = halt
            return
        }
        switch halt {
        case .stop: await model.turnOff()
        case .restart: await model.restart()
        }
    }

    private func askToRemove() {
        isRemoving = true
    }

    private func openLoginItems() {
        SMAppService.openSystemSettingsLoginItems()
    }

    private func showJobs() {
        openWindow(id: BuildHostWindow.id)
    }
}

/// The engines this Mac builds games with.
struct ThisMacEngines: View {
    let model: ThisMacHostModel
    let console: SystemFilesModel?
    var needsKeysOnly = false

    var body: some View {
        if !model.engines.isEmpty { section }
    }

    private var section: some View {
        Section {
            ForEach(model.engines) { engine in
                HostEngineRow(engine: engine, hostIsOn: model.isOn) {
                    await model.set(engine.id, to: $0)
                } retry: {
                    await model.checkEngines()
                }
            }
            if model.engines.contains(where: { $0.engine.problem?.code == Reason.consoleKeysNeeded.code }), let console {
                PageLink("Console Files") { ConsoleFilesView(model: console, needsKeysOnly: needsKeysOnly) }
            }
        } header: {
            Text("Engines")
        } footer: {
            Text("What this Mac builds games with. Builds already under way finish with the version they started with, and games on your devices keep working until you update them.")
        }
    }
}

/// How often this Mac looks for newer engines to build with.
struct ThisMacEngineUpdates: View {
    let model: ThisMacHostModel

    var body: some View {
        if !model.engines.isEmpty {
            Section("Engine Updates") {
                UpdateFrequencyRows(frequency: model.engineUpdates, last: model.engineCheck.last, canCheck: model.isOn) { frequency in
                    Task { await model.setEngineUpdates(frequency) }
                } check: {
                    Task { await model.checkEngines() }
                }
                if model.isOn, let problem = model.engineCheck.problem {
                    Text(problem.message)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }
}

/// The folders this Mac reads games from and keeps its builds in.
struct ThisMacFolders: View {
    private enum Picking {
        case games, builds
    }

    let model: ThisMacHostModel
    @State private var choosing = false
    @State private var choice = Picking.games

    var body: some View {
        if let folders = model.folders {
            gameFolders(folders)
            buildFolder(folders)
        }
    }

    private func gameFolders(_ folders: HostFolders) -> some View {
        Section {
            ForEach(folders.games) { folder in
                GameFolderRow(folder: folder, hostIsOn: model.isOn) {
                    Task { await model.removeGameFolder(folder.folder) }
                }
            }
            Button("Add Folder…") { choose(.games) }
                .fileImporter(isPresented: $choosing, allowedContentTypes: [.folder], allowsMultipleSelection: choice == .games) { result in
                    guard case .success(let folders) = result, let first = folders.first else { return }
                    Task {
                        switch choice {
                        case .games: await model.addGameFolders(folders)
                        case .builds: await model.setOutput(first)
                        }
                    }
                }
        } header: {
            Text("Game Folders")
        } footer: {
            Text("Potoo finds game files in these folders and their subfolders, however they’re arranged: NSP, XCI and NUP for Switch, and ISO, CSO, CHD, PBP and PKG for PSP. Updates and add-on content are matched to their games. Your files are never moved or changed.")
        }
    }

    private func buildFolder(_ folders: HostFolders) -> some View {
        Section {
            LabeledContent("Build Folder") {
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
                    Button("Use Default") { useDefault() }
                        .controllerFocus(action: useDefault)
                }
                Spacer()
                if FileManager.default.fileExists(atPath: folders.output.path) {
                    Button("Show in Finder") { showInFinder(folders.output) }
                        .controllerFocus { showInFinder(folders.output) }
                }
            }
        } header: {
            Text("Builds for Your Devices")
        } footer: {
            Text("What this Mac builds for your devices to download is kept here, apart from the games you play on this Mac, and each can take tens of gigabytes. Changing the folder restarts the build host; builds already made stay where they are.")
        }
    }

    private func useDefault() {
        Task { await model.setOutput(nil) }
    }

    private func showInFinder(_ folder: URL) {
        NSWorkspace.shared.activateFileViewerSelecting([folder])
    }

    private func choose(_ choice: Picking) {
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
                    if folder.presence == .connected, let problem = folder.found?.problem {
                        Text(problem.message)
                            .font(.caption)
                    }
                }
            } icon: {
                Image(systemName: folder.presence == .connected ? "folder" : "folder.badge.questionmark")
            }
        }
        .contextMenu { ChoiceMenu(sections: choices.sections) }
        .controllerOpens(choices)
    }

    private var choices: ChoiceList {
        var choices: [Choice] = []
        if folder.presence == .connected {
            choices.append(Choice(id: "show", title: Text("Show in Finder")) { NSWorkspace.shared.activateFileViewerSelecting([folder.folder]) })
        }
        choices.append(Choice(id: "remove", title: Text("Remove Folder"), role: .destructive, perform: remove))
        return ChoiceList(id: "folder-\(folder.folder.path)", title: Text(verbatim: folder.folder.lastPathComponent), choices: choices)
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
                } else if found.games > 0 || found.problem == nil {
                    Text("\(found.games) Games")
                }
            } else if hostIsOn {
                Text("Reading…")
            }
        }
    }
}
#endif
