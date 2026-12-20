import PotooAppModel
import SwiftUI

/// What a game takes on this device, part by part, and for each part the player can free what it
/// costs to do so, right under its button.
struct GameStorageSections: View {
    let model: InstallOptionsModel
    @State private var isConfirmingPreviousVersion = false

    var body: some View {
        if let storage = model.storage, !storage.isEmpty {
            Section("On This Device") {
                LabeledContent("Game") { size(storage.game) }
                if let previous = storage.previousVersion {
                    LabeledContent("Previous Version") { size(previous.bytes) }
                }
                if let caches = storage.caches {
                    LabeledContent("Caches") { size(caches.bytes) }
                }
                if storage.previousVersion != nil || storage.caches != nil {
                    LabeledContent("Total") { size(storage.total) }
                        .fontWeight(.semibold)
                }
            }
            if storage.caches != nil {
                Section {
                    AsyncButton("Clear Caches") { await model.clearCaches() }
                } footer: {
                    Text("Shaders the game has built are kept here so it starts faster, along with its logs. Clearing them makes the next start slower while the shaders are built again. Saves aren’t touched.")
                }
            }
            if storage.previousVersion != nil {
                Section {
                    Button("Remove Previous Version", role: .destructive) { isConfirmingPreviousVersion = true }
                        .confirmationDialog("Remove the Previous Version?", isPresented: $isConfirmingPreviousVersion, titleVisibility: .visible) {
                            Button("Remove", role: .destructive) { Task { await model.removePreviousVersion() } }
                        } message: {
                            Text("You can’t go back to it afterwards.")
                        }
                } footer: {
                    if model.canRollBack {
                        Text("The new version hasn’t started yet, and this is what the game goes back to if it doesn’t. Removing it frees the space but leaves nothing to go back to.")
                    } else {
                        Text("Frees the space. The game can’t go back to its previous version afterwards.")
                    }
                }
            }
        }
    }

    private func size(_ bytes: Int64) -> some View {
        Text(bytes, format: .byteCount(style: .file))
    }
}
