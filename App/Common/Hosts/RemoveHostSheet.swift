#if os(macOS)
import PotooAppModel
import PotooInterface
import SwiftUI

struct RemoveHostSheet: View {
    let model: ThisMacHostModel
    let quit: (() async -> Void)?
    @State private var deletesBuilds = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        RemovalSheet(title: "Remove Build Host", action: quit == nil ? "Remove" : "Remove and Quit", remove: remove) {
            Section {
                SizeRow(title: "Engines and Tools", bytes: model.contents?.engines)
                SizeRow(title: "Settings and Identity", bytes: model.contents?.settings)
                if !model.unfinished.isEmpty {
                    Label("\(model.unfinished.count) jobs aren’t finished and are canceled.", systemImage: "exclamationmark.triangle")
                }
            } footer: {
                if quit == nil {
                    Text("This Mac stops building games and leaves the build hosts of everyone who uses it. Your game files and the games you play on this Mac stay.")
                } else {
                    Text("This Mac stops building games and leaves the build hosts of everyone who uses it. Your game files stay. Then move the app to the Trash.")
                }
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
        guard await model.remove(builds: deletesBuilds) else { return }
        if let quit { await quit() } else { dismiss() }
    }
}

struct RemovalSheet<Content: View>: View {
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

struct SizeRow: View {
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

struct AbsentBuilds: View {
    var body: some View {
        Label("The finished builds stay, because their drive isn’t connected.", systemImage: "externaldrive.badge.exclamationmark")
    }
}
#endif
