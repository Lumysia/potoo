#if os(macOS)
import PotooAppModel
import PotooInterface
import ServiceManagement
import SwiftUI

/// The host this Mac can run for its owner's devices and the people they allow: its background
/// service, its name and friend code to share, who may use it, the folders it reads and keeps,
/// and what it makes.
struct ThisMacHostPage: View {
    private enum Picking {
        case games, builds
    }

    private enum Halt {
        case stop, restart
    }

    let hosts: BuildHostsModel
    let model: ThisMacHostModel
    @State private var choosing = false
    @State private var choice = Picking.games
    @State private var halting: Halt?
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        SettingsForm {
            sections
        }
        .busyScope()
        .navigationTitle("This Mac")
        .task { await hosts.follow() }
        .failureAlert(Binding(get: { model.failure }, set: { model.failure = $0 }))
        .question($halting, question)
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

    @ViewBuilder private var sections: some View {
        service
        if case .on(let card?) = model.state {
            sharing(card)
        }
        if !model.people.isEmpty {
            people
        }
        if let folders = model.folders {
            gameFolders(folders)
            buildFolder(folders)
        }
        if case .on = model.state {
            pipelineArchives
        }
    }

    private var service: some View {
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
                Text("Allow Potoo in System Settings › General › Login Items & Extensions so it can build in the background.")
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
                Spacer()
                if model.isOn {
                    Button("Show Jobs and Builds…", action: showJobs)
                        .controllerFocus(action: showJobs)
                }
            }
        } header: {
            Text("Background Service")
        } footer: {
            Text("Runs while Potoo is closed and starts when you log in, until you stop it.")
        }
    }

    private func sharing(_ card: HostCard) -> some View {
        Section {
            LabeledContent("Name") { Text(verbatim: card.name) }
            LabeledContent("Friend Code") {
                Text(verbatim: card.friendCode).font(.body.monospaced())
            }
            .copyable(card.friendCode, sharing: true)
            VStack(spacing: 12) {
                if let image = QRCode.image(for: Data(card.friendCode.utf8)) {
                    image
                        .interpolation(.none)
                        .resizable()
                        .scaledToFit()
                        .frame(maxWidth: 120)
                        .accessibilityLabel(Text("Code to scan"))
                }
                ShareLink(item: card.friendCode) {
                    Label("Share Friend Code", systemImage: "square.and.arrow.up")
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 4)
        } header: {
            Text("Share This Mac")
        } footer: {
            Text("Show this code to the person who wants to use this Mac, or send it to them.")
        }
    }

    private var people: some View {
        Section("People") {
            ForEach(model.people) { person in
                HostPersonRow(person: person) { allow in await model.answer(person, allow: allow) }
            }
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
            Text("Potoo finds NSP and XCI game files in these folders and their subfolders, however they’re arranged, and matches updates and add-on content to their games. Your files are never moved or changed.")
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

    private var pipelineArchives: some View {
        Section {
            Toggle("Make Pipeline Archives", isOn: Binding(get: { model.makesPipelineArchives }, set: { on in
                Task { await model.setMakesPipelineArchives(on) }
            }))
        } footer: {
            Text("Compiling takes a long time for big games. With it off, each device builds its own pipelines the first time it plays.")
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

    private func openLoginItems() {
        SMAppService.openSystemSettingsLoginItems()
    }

    private func showJobs() {
        openWindow(id: BuildHostWindow.id)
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

private struct HostPersonRow: View {
    let person: HostPerson
    let answer: (Bool) async -> Void
    @ScaledMetric(relativeTo: .body) private var icon: CGFloat = 34

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "person.crop.circle.fill")
                .font(.system(size: icon))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: person.name)
                Text(person.isAllowed ? "Can build games on this Mac" : "Wants to build games on this Mac")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if person.isAllowed {
                AsyncButton("Remove", role: .destructive) { await answer(false) }
                    .buttonStyle(.bordered)
                    .controllerFocus()
            } else {
                AsyncButton("Decline") { await answer(false) }
                    .buttonStyle(.bordered)
                    .controllerFocus()
                AsyncButton("Allow") { await answer(true) }
                    .buttonStyle(.borderedProminent)
                    .controllerFocus()
            }
        }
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
                } else {
                    Text("\(found.games) Games")
                }
            } else if hostIsOn {
                Text("Reading…")
            }
        }
    }
}
#endif
