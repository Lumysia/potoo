import PotooAppModel
import PotooInterface
import SwiftUI

struct OfferTile: View {
    let offer: GameOffer
    let platform: String?
    let isSelected: Bool
    let showDetail: () -> Void
    let get: () -> Void
    @State private var isHovered = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button(action: showDetail) {
                OfferCover(offer: offer)
            }
            .buttonStyle(.plain)
            .accessibilityHidden(true)
            .coverTransitionSource(offer.id)
            .inputFocus(isSelected, .lift)
            .overlay(alignment: .bottomTrailing) {
                TileAction(isShown: showsAction, action: get) { Text("Get") }
                    .accessibilityLabel(Text("Get \(offer.game.name.resolved())"))
            }
            Button(action: showDetail) {
                OfferSummary(offer: offer, platform: platform, nameLines: 2)
            }
            .buttonStyle(.wholeArea)
            .accessibilityHint(Text("Shows details"))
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
    let offer: GameOffer
    let platform: String?
    let isSelected: Bool
    let showDetail: () -> Void
    let get: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Button(action: showDetail) {
                OfferCover(offer: offer)
            }
            .buttonStyle(.plain)
            .accessibilityHidden(true)
            .frame(width: 62)
            .coverTransitionSource(offer.id)
            .inputFocus(isSelected, .lift)
            Button(action: showDetail) {
                OfferSummary(offer: offer, platform: platform, nameLines: 3)
            }
            .buttonStyle(.wholeArea)
            .accessibilityHint(Text("Shows details"))
            Button(action: get) {
                Text("Get").fontWeight(.semibold).frame(minWidth: 48)
            }
            .secondaryButton()
            .buttonBorderShape(.capsule)
            .accessibilityLabel(Text("Get \(offer.game.name.resolved())"))
        }
    }
}

private struct OfferSummary: View {
    let offer: GameOffer
    let platform: String?
    let nameLines: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(offer.game.name.resolved()).font(.headline).lineLimit(nameLines)
            PlatformLabel(name: platform)
            if let version = offer.game.versions.last {
                Text(version.shown).font(.subheadline).foregroundStyle(.secondary)
            }
            OfferHosts(offer: offer)
        }
        .multilineTextAlignment(.leading)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct OfferCover: View {
    let offer: GameOffer
    @State private var artwork = GameArtwork()

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: GameCover.defaultRadius, style: .continuous)
        shape
            .fill(.fill.tertiary)
            .aspectRatio(1, contentMode: .fit)
            .overlay {
                if let image = artwork.image(for: offer.cover) {
                    Image(decorative: image, scale: 1).resizable().interpolation(.high).scaledToFill()
                } else {
                    Image(systemName: "gamecontroller.fill").font(.title2).foregroundStyle(.secondary)
                }
            }
            .clipShape(shape)
            .gameArtwork(offer.cover, into: $artwork)
            .accessibilityHidden(true)
    }
}

private struct OfferHosts: View {
    let offer: GameOffer

    var body: some View {
        if !offer.otherHosts.isEmpty {
            Text("Also on \(offer.otherHosts.map(\.name).formatted(.list(type: .and)))")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }
}

struct GetGameSheet: View {
    let offer: GameOffer
    let get: (InstallPlan) async -> Reason?
    @Environment(\.dismiss) private var dismiss
    @State private var failure: Reason?

    var body: some View {
        NavigationStack {
            InstallPlanView(sources: offer.sources) { plan in
                failure = await get(plan)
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
