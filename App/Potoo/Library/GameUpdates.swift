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

    var body: some View {
        let waiting = library.updates
        AsyncButton {
            failure = await library.updateAll()
        } label: {
            let label = Label(waiting.count == 1 ? "Update" : "Update All", systemImage: "arrow.down.circle")
            if width == .regular {
                label.labelStyle(.titleAndIcon)
            } else {
                label.labelStyle(.iconOnly)
            }
        }
        .help(waiting.map(\.name).formatted(.list(type: .and)))
    }
}

/// The mark on a game's picture that a newer build of it is waiting: the arrow the App Store
/// draws on a download, on the accent colour.
struct UpdateBadge: View {
    let size: CGFloat

    var body: some View {
        Image(systemName: "arrow.down")
            .font(.system(size: size * 0.52, weight: .bold))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(Color.accentColor.gradient, in: .circle)
            .overlay(Circle().strokeBorder(.white.opacity(0.85), lineWidth: size / 14))
            .shadow(color: .black.opacity(0.28), radius: 2, y: 1)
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
