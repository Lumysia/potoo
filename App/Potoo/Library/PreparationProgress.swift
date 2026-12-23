import PotooAppModel
import PotooInterface
import SwiftUI

/// How far a game's preparation is, the same in the Library, in Downloads and on the game's
/// page. The bar is there for as long as something is being prepared, filled when there is a
/// number and moving when there isn't, and the line under it always keeps its place, so a row
/// never changes height while the host goes from one step to the next. The line says what is
/// going on and how far: the step, what it has counted and how long it still needs while the
/// host builds, how many builds come first while it waits for its turn, the bytes with the
/// speed and the time left while the game downloads. Where the
/// whole line doesn't fit, the time goes first, then the step's number or the speed.
struct PreparationProgress: View {
    let preparation: InstallState.Preparation

    var body: some View {
        if preparation.isUnderWay {
            VStack(alignment: .leading, spacing: 3) {
                PreparationBar(fraction: preparation.fraction)
                PreparationDetail(preparation: preparation)
                    .font(.caption)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
    }
}

/// A game's preparation as it moves, for a view that shows how far it is; only what is inside
/// is drawn again with every step of it.
struct LivePreparation<Content: View>: View {
    let game: Game
    @ViewBuilder let content: (InstallState.Preparation) -> Content
    @Environment(AppModel.self) private var app

    var body: some View {
        if let preparation = game.install.preparation {
            content(app.downloads.current(preparation, of: game.id))
        }
    }
}

/// What is going on with a game's preparation and how far it is in one line, for a place with no
/// room for a line each; the place draws the bar where it has room for it.
struct PreparationLine: View {
    let preparation: InstallState.Preparation

    var body: some View {
        Group {
            if case .building(.running, paused: nil) = preparation {
                PreparationDetail(preparation: preparation)
            } else {
                ViewThatFits(in: .horizontal) {
                    Text(verbatim: preparation.systemLine)
                    Text(verbatim: preparation.summary)
                }
            }
        }
        .monospacedDigit()
        .lineLimit(1)
    }
}

/// How far a preparation is, in the longest line that fits.
private struct PreparationDetail: View {
    let preparation: InstallState.Preparation

    var body: some View {
        switch preparation {
        case .building(.running(let progress), paused: nil):
            ViewThatFits(in: .horizontal) {
                Self.joined([progress.line, progress.timeLeft])
                progress.line
                Self.joined([Text(buildStep: progress.step.name), progress.counted])
                Text(buildStep: progress.step.name)
            }
        case .building(.queued(let ahead), _) where ahead > 0:
            Text(verbatim: BuildStanding.aheadLine(ahead) ?? "")
        case .building(.queued, paused: nil):
            Text("Starting…")
        case .downloading(let transfer) where transfer.toDownload > 0:
            ViewThatFits(in: .horizontal) {
                Self.joined([transfer.bytesLine, transfer.speedLine, transfer.timeLeftLine])
                Self.joined([transfer.bytesLine, transfer.speedLine])
                Text(verbatim: transfer.bytesLine)
            }
        default:
            Text(verbatim: " ")
                .accessibilityHidden(true)
        }
    }

    private static func joined(_ parts: [Text?]) -> Text {
        let parts = parts.compactMap { $0 }
        return parts.dropFirst().reduce(parts.first ?? Text(verbatim: "")) { Text("\($0) · \($1)") }
    }

    private static func joined(_ parts: [String?]) -> Text {
        Text(verbatim: parts.compactMap { $0 }.joined(separator: " · "))
    }
}

/// The bar of a preparation: a share of the whole when the host says one, and a bar that only
/// shows work is going on when it doesn't.
struct PreparationBar: View {
    let fraction: Double?

    var body: some View {
        if let fraction {
            ProgressView(value: min(max(fraction, 0), 1))
        } else {
            ProgressView()
                .progressViewStyle(.linear)
        }
    }
}

extension InstallState.Preparation {
    /// Whether work is going on now, on the host or on this device.
    var isUnderWay: Bool {
        switch self {
        case .building, .downloading, .placing: true
        case .downloadable, .failed: false
        }
    }

    /// How much of the work in hand is done: of the whole job while the host builds, and of the
    /// bytes while the game downloads.
    var fraction: Double? {
        switch self {
        case .building(.running(let progress), let paused): progress.bar ?? (paused == nil ? nil : 0)
        case .building(_, let paused): paused == nil ? nil : 0
        case .downloading(let transfer): transfer.fraction
        default: nil
        }
    }

    /// The same as a number the system's progress display can always show: what is downloaded
    /// is all there when the game is being laid out, and nothing is there before a number exists.
    var workFraction: Double {
        if case .placing = self { 1 } else { fraction ?? 0 }
    }
}
