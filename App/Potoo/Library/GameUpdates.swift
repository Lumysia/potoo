import PotooAppModel
import PotooInterface
import SwiftUI

struct UpdatesSection: View {
    let list: DownloadsList
    let library: LibraryModel
    let open: (TitleID) -> Void
    @Binding var failure: Reason?

    var body: some View {
        let batch = list.batch
        Section("Updates") {
            if batch.games > 1 {
                AllUpdatesRow(batch: batch, library: library, failure: $failure)
            }
            ForEach(list.updates) { row in
                switch row.state {
                case .waiting(let update):
                    DownloadRowLayout(title: row.id, name: row.name) {
                        UpdateSummary(update: update)
                    } accessory: {
                        AsyncButton { failure = await library.install(row.id) } label: { UpdateButtonLabel(title: "Update") }
                            .updateButton()
                            .accessibilityLabel(Text("Update \(row.name)"))
                    }
                case .preparing(let preparation):
                    PreparingRow(row: row, preparation: preparation, open: open)
                }
            }
        }
    }
}

private struct AllUpdatesRow: View {
    let batch: UpdateBatch
    let library: LibraryModel
    @Binding var failure: Reason?
    @State private var isConfirming = false

    var body: some View {
        LabeledContent {
            AsyncButton {
                if batch.needsConfirmation { isConfirming = true } else { failure = await library.updateAll() }
            } label: {
                UpdateButtonLabel(title: "Update All")
            }
            .updateButton()
            .question(isPresented: $isConfirming) { confirmation }
        } label: {
            Text("All Updates")
            if batch.download > 0 {
                batch.isComplete ? Text("About \(size)") : Text("At least \(size)")
            }
        }
    }

    private var size: String { batch.download.formatted(.byteCount(style: .file)) }

    private var confirmation: ChoiceList {
        let message = batch.isComplete
            ? Text("About \(size) to download. \(batch.large) games have large updates: all of their shaders are prepared again, so it takes longer than usual.")
            : Text("At least \(size) to download. \(batch.large) games have large updates: all of their shaders are prepared again, so it takes longer than usual.")
        return ChoiceList(id: "update-all", title: Text("Update \(batch.games) Games?"), message: message, choices: [
            Choice(id: "update", title: Text("Update All")) { Task { failure = await library.updateAll() } },
        ])
    }
}

private struct UpdateButtonLabel: View {
    let title: LocalizedStringKey

    var body: some View {
        Text(title)
            .fontWeight(.semibold)
            .frame(minWidth: 48)
            .fixedSize()
    }
}

private extension View {
    func updateButton() -> some View {
        secondaryButton()
            .buttonBorderShape(.capsule)
            .controllerFocus()
    }
}

private struct UpdateSummary: View {
    let update: GameUpdate

    var body: some View {
        let size = update.estimate.map { Text("About \($0.download.formatted(.byteCount(style: .file)))") }
        let parts = [size].compactMap(\.self) + GameUpdate.Change.allCases.filter(update.changes.contains).map(name)
        if let first = parts.first {
            parts.dropFirst().reduce(first) { Text("\($0) · \($1)") }
        }
        if update.estimate?.remakesShaders == true {
            Text("Prepares all shaders again")
                .font(.footnote)
        }
    }

    private func name(_ change: GameUpdate.Change) -> Text {
        switch change {
        case .gameVersion: update.gameVersion.map { Text("Version \($0.shown)") } ?? Text("Other Game Version")
        case .addOns: Text("Changed Add-ons")
        case .codeMods: Text("Changed Mods")
        case .engine: Text(verbatim: update.engine ?? "")
        }
    }
}

struct UpdateNote: View {
    let estimate: GameUpdate.Estimate

    var body: some View {
        let size = estimate.download.formatted(.byteCount(style: .file))
        Group {
            if estimate.remakesShaders {
                Text("Large update, about \(size). All of this game’s shaders are prepared again, so it takes longer than usual.")
            } else {
                Text("About \(size). Only what changed is downloaded.")
            }
        }
        .font(.footnote)
        .foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)
    }
}
