import PotooAppModel
import PotooInterface
import SwiftUI

struct GameCard: View {
    let game: LibraryModel.Game

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            GameCover(game: game)
            VStack(alignment: .leading, spacing: 2) {
                Text(game.name)
                    .font(.headline)
                    .lineLimit(2)
                GameStatus(game: game)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

struct FeaturedGame: View {
    let game: LibraryModel.Game

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .center, spacing: 20) {
                GameCover(game: game)
                    .frame(width: 180)
                details
                Spacer(minLength: 0)
            }
            VStack(alignment: .leading, spacing: 12) {
                GameCover(game: game)
                details
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Continue Playing")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
            Text(game.name)
                .font(.title2.bold())
            GameStatus(game: game)
        }
    }
}

struct GameCover: View {
    let game: LibraryModel.Game

    var body: some View {
        RoundedRectangle(cornerRadius: 16, style: .continuous)
            .fill(tint.gradient)
            .aspectRatio(1, contentMode: .fit)
            .overlay {
                Text(monogram)
                    .font(.system(size: 48, weight: .bold, design: .rounded))
                    .foregroundStyle(.white.opacity(0.9))
                    .minimumScaleFactor(0.5)
                    .padding()
            }
            .accessibilityHidden(true)
    }

    private var monogram: String {
        game.name.split(separator: " ").prefix(2).compactMap(\.first).map(String.init).joined()
    }

    private var tint: Color {
        let hash = game.id.rawValue.unicodeScalars.reduce(UInt64(0xcbf2_9ce4_8422_2325)) { ($0 ^ UInt64($1.value)) &* 0x100_0000_01b3 }
        return Color(hue: Double(hash % 360) / 360, saturation: 0.55, brightness: 0.75)
    }
}

struct GameStatus: View {
    let game: LibraryModel.Game

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Group {
                if let preparation = game.install.preparation {
                    preparationText(preparation)
                } else if !game.isInstalled {
                    Text("Not on This Device")
                } else if game.install.blocked != nil {
                    Text("Can’t Play on This Device")
                } else if let lastPlayed = game.lastPlayed {
                    Text("Played \(lastPlayed, format: .relative(presentation: .named))")
                } else {
                    Text("Ready to Play")
                }
            }
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .lineLimit(2)
            if case .downloading(let transfer) = game.install.preparation, let fraction = transfer.fraction {
                ProgressView(value: fraction)
            }
        }
    }

    private func preparationText(_ preparation: InstallState.Preparation) -> Text {
        switch preparation {
        case .building: Text("Preparing on Build Host")
        case .downloadable: Text("Ready to Download")
        case .downloading(let transfer):
            if let fraction = transfer.fraction {
                Text("Downloading \(fraction, format: .percent.precision(.fractionLength(0)))")
            } else {
                Text("Downloading")
            }
        case .placing: Text("Installing")
        case .failed: Text("Couldn’t Prepare")
        }
    }
}
