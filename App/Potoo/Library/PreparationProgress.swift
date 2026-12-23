import PotooAppModel
import PotooInterface
import SwiftUI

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
    var isUnderWay: Bool {
        switch self {
        case .building, .downloading, .placing: true
        case .downloadable, .failed: false
        }
    }

    var fraction: Double? {
        switch self {
        case .building(.running(let progress), let paused): progress.bar ?? (paused == nil ? nil : 0)
        case .building(_, let paused): paused == nil ? nil : 0
        case .downloading(let transfer): transfer.fraction
        default: nil
        }
    }

    var workFraction: Double {
        if case .placing = self { 1 } else { fraction ?? 0 }
    }
}
