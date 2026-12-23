import PotooAppModel
import PotooInterface
import SwiftUI

/// A host's offer in the grid, with Get where a game's tile has Play.
struct OfferTile: View {
    let offer: LibraryModel.Offer
    let isSelected: Bool
    let get: () -> Void
    @State private var isHovered = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            OfferCover(offer: offer)
                .inputFocus(isSelected, .lift)
                .overlay(alignment: .bottomTrailing) {
                    TileAction(isShown: showsAction, action: get) { Text("Get") }
                        .accessibilityLabel(Text("Get \(offer.game.name.resolved())"))
                }
            VStack(alignment: .leading, spacing: 3) {
                Text(offer.game.name.resolved()).font(.headline).lineLimit(2)
                if let version = offer.game.versions.last {
                    Text(version.shown).font(.subheadline).foregroundStyle(.secondary)
                }
                OfferHosts(offer: offer)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .onHover { isHovered = $0 }
    }

    private var showsAction: Bool {
        #if os(macOS)
        isHovered
        #else
        true
        #endif
    }
}

struct OfferRow: View {
    let offer: LibraryModel.Offer
    let isSelected: Bool
    let get: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            OfferCover(offer: offer)
                .frame(width: 62)
                .inputFocus(isSelected, .lift)
            VStack(alignment: .leading, spacing: 3) {
                Text(offer.game.name.resolved()).font(.headline).lineLimit(3)
                if let version = offer.game.versions.last {
                    Text(version.shown).font(.subheadline).foregroundStyle(.secondary)
                }
                OfferHosts(offer: offer)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Button(action: get) {
                Text("Get").fontWeight(.semibold).frame(minWidth: 48)
            }
            .buttonStyle(.bordered)
            .buttonBorderShape(.capsule)
            .accessibilityLabel(Text("Get \(offer.game.name.resolved())"))
        }
    }
}

/// The picture of a game a host offers and this device doesn't have yet.
private struct OfferCover: View {
    let offer: LibraryModel.Offer
    @State private var artwork = GameArtwork()

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: GameCover.defaultRadius, style: .continuous)
        shape
            .fill(Theme.placeholder.gradient)
            .aspectRatio(1, contentMode: .fit)
            .overlay {
                if let image = artwork.image(for: offer.cover) {
                    Image(decorative: image, scale: 1).resizable().interpolation(.high).scaledToFill()
                } else {
                    Image(systemName: "gamecontroller.fill").font(.title2).foregroundStyle(Theme.onFill.opacity(0.9))
                }
            }
            .clipShape(shape)
            .gameArtwork(offer.cover, into: $artwork)
            .accessibilityHidden(true)
    }
}

private struct OfferHosts: View {
    let offer: LibraryModel.Offer

    var body: some View {
        if !offer.otherHosts.isEmpty {
            Text("Also on \(offer.otherHosts.map(\.name).formatted(.list(type: .and)))")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }
}

struct GetGameSheet: View {
    let offer: LibraryModel.Offer
    let model: LibraryModel
    @Environment(\.dismiss) private var dismiss
    @State private var failure: Reason?

    var body: some View {
        NavigationStack {
            InstallPlanView(sources: offer.sources) { plan in
                failure = await model.get(plan)
                if failure == nil { dismiss() }
            }
            .toolbarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
            .failureAlert($failure)
        }
    }
}
