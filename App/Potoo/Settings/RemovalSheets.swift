#if os(macOS)
import PotooAppModel
import PotooInterface
import SwiftUI

struct RemoveHostSheet: View {
    let model: ThisMacHostModel
    @State private var deletesBuilds = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        RemovalSheet(title: "Remove Build Host", action: "Remove", remove: remove) {
            Section {
                SizeRow(title: "Engines and Tools", bytes: model.contents?.engines)
                SizeRow(title: "Settings and Identity", bytes: model.contents?.settings)
                if !model.unfinished.isEmpty {
                    Label("\(model.unfinished.count) jobs aren’t finished and are canceled.", systemImage: "exclamationmark.triangle")
                }
            } footer: {
                Text("This Mac stops building games and leaves the build hosts of everyone who uses it. Your game files and the games you play on this Mac stay.")
            }
            Section {
                if let contents = model.contents, contents.builds == nil {
                    AbsentBuilds()
                } else {
                    Toggle(isOn: $deletesBuilds) {
                        SizeRow(title: "Also Delete Finished Builds", bytes: model.contents?.builds)
                    }
                }
            } footer: {
                Text("Builds you keep are used again if you set up a build host here later.")
            }
        }
        .task { await model.measure() }
        .failureAlert(Binding(get: { model.failure }, set: { model.failure = $0 }))
    }

    private func remove() async {
        if await model.remove(builds: deletesBuilds) { dismiss() }
    }
}

struct RemoveDataSection: View {
    let players: PlayersModel
    @State private var isAsking = false

    var body: some View {
        Section {
            Button("Remove Potoo Data from This Mac…", role: .destructive) { isAsking = true }
                .controllerFocus { isAsking = true }
                .disabled(players.isBusy)
        } footer: {
            Text("Do this before you move Potoo to the Trash. macOS deletes only the app itself and leaves the rest.")
        }
        .presentsSheet(isPresented: $isAsking) { RemoveDataSheet(players: players) }
    }
}

private struct RemoveDataSheet: View {
    let players: PlayersModel
    @State private var removal: DataRemoval?
    @State private var failure: Reason?

    var body: some View {
        RemovalSheet(title: "Remove Potoo Data", action: "Remove and Quit", remove: remove) {
            Section {
                if let removal, removal.device.games == nil {
                    Label("The games on “\(removal.device.gamesVolume)” stay, because the drive isn’t connected.", systemImage: "externaldrive.badge.exclamationmark")
                } else {
                    SizeRow(title: "Games on This Mac", bytes: removal?.device.games)
                }
                SizeRow(title: "Players, Saves and Settings", bytes: removal?.device.others)
                if let host = removal?.host {
                    SizeRow(title: "Build Host and Its Builds", bytes: host.total)
                    if host.builds == nil { AbsentBuilds() }
                }
            } footer: {
                Text("Your game files, your screenshots in the Pictures folder, saves you exported or sync with a folder, and anything in iCloud stay.")
            }
            Section {
                Label("Export your saves first if you want to keep them.", systemImage: "square.and.arrow.up")
                if removal?.hasIdentity == true {
                    Label("Save your recovery phrase first if this Mac is your only device or manages your other devices. Without it, your online identity and your friends can’t be brought back.", systemImage: "key")
                }
            }
        }
        .task { removal = await players.dataRemoval() }
        .failureAlert($failure)
    }

    private func remove() async {
        failure = await players.removeData(for: OwnerPurpose.removeData)
    }
}

private struct RemovalSheet<Content: View>: View {
    let title: LocalizedStringKey
    let action: LocalizedStringKey
    let remove: () async -> Void
    @ViewBuilder let content: Content
    @State private var isRemoving = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            SettingsForm { content }
                .navigationTitle(title)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { dismiss() }
                            .controllerFocus(isDefault: true, isInBar: true) { dismiss() }
                            .disabled(isRemoving)
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        AsyncButton(action, role: .destructive) {
                            isRemoving = true
                            await remove()
                            isRemoving = false
                        }
                        .controllerFocus(isInBar: true)
                    }
                }
        }
        .busyScope()
        .sheetSize()
        .interactiveDismissDisabled(isRemoving)
    }
}

private struct SizeRow: View {
    let title: LocalizedStringKey
    let bytes: Int64?

    var body: some View {
        LabeledContent(title) {
            if let bytes {
                Text(bytes, format: .byteCount(style: .file))
            } else {
                ProgressView().controlSize(.small)
            }
        }
    }
}

private struct AbsentBuilds: View {
    var body: some View {
        Label("The finished builds stay, because their drive isn’t connected.", systemImage: "externaldrive.badge.exclamationmark")
    }
}
#endif
