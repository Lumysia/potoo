import PotooAppModel
import PotooInterface
import SwiftUI

/// A mod sent in a chat: what it is for, and a way to get it.
struct ModCard: View {
    let entry: WorkshopEntry
    let isMine: Bool
    @Environment(AppModel.self) private var app
    @State private var offer: ModOffer?
    @State private var isGetting = false
    @State private var problem: Reason?

    private static let symbolSide: CGFloat = 44

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(.fill.secondary)
                    .frame(width: Self.symbolSide, height: Self.symbolSide)
                    .overlay {
                        Image(systemName: "puzzlepiece.extension.fill")
                            .font(.title3)
                            .foregroundStyle(.secondary)
                    }
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: entry.name.resolved(for: Locale.preferredLanguages))
                        .font(.headline)
                        .foregroundStyle(.primary)
                    Group {
                        if let game {
                            Text("Mod for \(game)")
                        } else {
                            Text("Mod")
                        }
                    }
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                }
            }
            .accessibilityElement(children: .combine)
            if !isMine { action }
        }
        .padding(12)
        .background(.fill.tertiary, in: .rect(cornerRadius: 18))
        .task { offer = await app.offer(of: entry) }
        .failureAlert($problem)
    }

    private var game: String? {
        app.library.games.first { entry.games.contains($0.id) }?.name
    }

    @ViewBuilder
    private var action: some View {
        switch offer {
        case .offered:
            Button {
                Task {
                    isGetting = true
                    problem = await app.get(entry)
                    offer = await app.offer(of: entry)
                    isGetting = false
                }
            } label: {
                if isGetting {
                    ProgressView()
                        .frame(maxWidth: .infinity)
                } else {
                    Text("Get")
                        .frame(maxWidth: .infinity)
                }
            }
            .buttonStyle(.borderedProminent)
            .disabled(isGetting)
        case .onDevice:
            Text("On this device. Turn it on in the game’s settings, under Mods.")
                .font(.footnote)
                .foregroundStyle(.secondary)
        case .unavailable:
            Text("This copy of the mod is no longer on offer.")
                .font(.footnote)
                .foregroundStyle(.secondary)
        case nil:
            EmptyView()
        }
    }
}
