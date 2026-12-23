import PotooAppModel
import PotooInterface
import SwiftUI

/// The one place that asks for newer builds: a button in the toolbar of Home and the Library,
/// there only while a game on this device has a newer build waiting, as the App Store has its
/// Update All at the top of its list.
struct UpdatesToolbarItem: ToolbarContent {
    let library: LibraryModel
    @Binding var failure: Reason?

    var body: some ToolbarContent {
        if !library.updates.isEmpty {
            ToolbarItem {
                UpdateAllButton(library: library, failure: $failure)
            }
        }
    }
}

private struct UpdateAllButton: View {
    let library: LibraryModel
    @Binding var failure: Reason?
    @Environment(\.horizontalSizeClass) private var width
    @State private var isConfirming = false

    var body: some View {
        let waiting = library.updates
        let batch = library.updateBatch
        AsyncButton {
            if batch.needsConfirmation { isConfirming = true } else { failure = await library.updateAll() }
        } label: {
            let label = Label(waiting.count == 1 ? "Update" : "Update All", systemImage: "arrow.down.circle")
            if width == .regular {
                label.labelStyle(.titleAndIcon)
            } else {
                label.labelStyle(.iconOnly)
            }
        }
        .help(waiting.map(\.name).formatted(.list(type: .and)))
        .question(isPresented: $isConfirming) { confirmation(batch) }
        .controllerFocus(isInBar: true, shape: width == .regular ? .capsule : .circle)
    }
}

private extension UpdateAllButton {
    func confirmation(_ batch: UpdateBatch) -> ChoiceList {
        let size = batch.download.formatted(.byteCount(style: .file))
        let message = batch.isComplete
            ? Text("About \(size) to download. \(batch.large) games have large updates: all of their shaders are prepared again, so it takes longer than usual.")
            : Text("At least \(size) to download. \(batch.large) games have large updates: all of their shaders are prepared again, so it takes longer than usual.")
        return ChoiceList(id: "update-all", title: Text("Update \(batch.games) Games?"), message: message, choices: [
            Choice(id: "update", title: batch.games == 1 ? Text("Update") : Text("Update All")) { Task { failure = await library.updateAll() } },
        ])
    }
}

/// What a game's update means for the player, under its Update button: how much it downloads, and
/// whether the game's shaders are made again, which is what makes one large and slow.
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

/// The mark on a game's picture that a newer build of it is waiting: the arrow the App Store
/// draws on a download, on the accent colour.
struct UpdateBadge: View {
    let size: CGFloat

    var body: some View {
        Image(systemName: "arrow.down")
            .font(.system(size: size * 0.52, weight: .bold))
            .foregroundStyle(Theme.onFill)
            .frame(width: size, height: size)
            .background(.tint, in: .circle)
            .overlay(Circle().strokeBorder(Theme.onFill.opacity(0.85), lineWidth: size / 14))
            .shadow(color: Theme.shadow.opacity(0.28), radius: 2, y: 1)
            .accessibilityHidden(true)
    }
}

extension View {
    /// Marks a game's picture in its top corner while the game has a newer build waiting.
    func updateBadge(for game: Game, size: CGFloat = 24) -> some View {
        overlay(alignment: .topTrailing) {
            if game.hasUpdate {
                UpdateBadge(size: size)
                    .padding(size / 3)
                    .transition(.scale.combined(with: .opacity))
            }
        }
        .animation(.snappy, value: game.hasUpdate)
    }
}
