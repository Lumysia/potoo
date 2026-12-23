import PotooAppModel
import SwiftUI

/// What a game takes on this device, part by part, and for each part the player can free what it
/// costs to do so, right under its button.
struct GameStorageSections: View {
    let model: InstallOptionsModel
    @State private var isConfirmingPreviousVersion = false
    @State private var isConfirmingRecords = false

    var body: some View {
        if let storage = model.storage, !storage.isEmpty {
            Section {
                LabeledContent("Game") { size(storage.game) }
                if let previous = storage.previousVersion {
                    LabeledContent("Previous Version") { size(previous.size) }
                }
                if let caches = storage.caches {
                    LabeledContent("Caches") { size(caches.size) }
                }
                if storage.previousVersion != nil || storage.caches != nil {
                    LabeledContent("Total") { size(storage.total) }
                        .fontWeight(.semibold)
                }
                if storage.shared > 0 {
                    LabeledContent("Shared with This Mac’s Build Host") { size(storage.shared) }
                        .foregroundStyle(.secondary)
                }
            } header: {
                Text("On This Device")
            } footer: {
                if storage.shared > 0 {
                    Text("The build host on this Mac holds the same files, so they take this space only once and are counted in the sizes above. Removing the game here frees only the rest until the host lets them go too.")
                }
            }
            if storage.caches != nil {
                Section {
                    AsyncButton("Clear Caches") { await model.clearCaches() }
                } footer: {
                    Text("Shaders the game has built are kept here so it starts faster, along with its logs. Clearing them makes the next start slower while the shaders are built again. Saves aren’t touched.")
                }
            }
            if let previous = storage.previousVersion {
                Section {
                    Button("Remove Previous Version", role: .destructive) { isConfirmingPreviousVersion = true }
                        .confirmationDialog("Remove the Previous Version?", isPresented: $isConfirmingPreviousVersion, titleVisibility: .visible) {
                            Button("Remove", role: .destructive) { Task { await model.removePreviousVersion() } }
                        } message: {
                            Text("You can’t go back to it afterwards.")
                        }
                } footer: {
                    if model.canRollBack {
                        Text("The new version hasn’t started yet, and this is what the game goes back to if it doesn’t. Removing it frees \(previous.bytes, format: .byteCount(style: .file)) but leaves nothing to go back to.")
                    } else {
                        Text("Frees \(previous.bytes, format: .byteCount(style: .file)). The game can’t go back to its previous version afterwards.")
                    }
                }
            }
        }
        records
    }

    @ViewBuilder
    private var records: some View {
        if let records = model.records {
            Section {
                LabeledContent("Records", value: records.count, format: .number)
                LabeledContent("Size") { size(records.bytes) }
                if let changed = records.changed {
                    LabeledContent("Last Changed") { Text(changed, format: .dateTime.year().month().day()) }
                }
                Button("Delete Online Records", role: .destructive) { isConfirmingRecords = true }
                    .confirmationDialog("Delete Your Online Records for This Game?", isPresented: $isConfirmingRecords, titleVisibility: .visible) {
                        Button("Delete", role: .destructive) { Task { await model.deleteRecords() } }
                    } message: {
                        Text("Your scores go from all your devices and from your friends’ boards. You can’t undo this.")
                    }
            } header: {
                Text("Online Records")
            } footer: {
                Text("Scores and other things the game’s online play keeps for you. Your saves aren’t part of this.")
            }
        }
    }

    private func size(_ bytes: Int64) -> some View {
        Text(bytes, format: .byteCount(style: .file))
    }
}
