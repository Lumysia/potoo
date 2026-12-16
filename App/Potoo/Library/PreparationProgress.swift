import PotooInterface
import SwiftUI

/// How far a game's preparation is, the same in the Library, in Downloads and on the game's
/// page. The bar is there for as long as something is being prepared, filled when there is a
/// number and moving when there isn't, and the line under it always keeps its place, so a row
/// never changes height while the host goes from one step to the next. The line says what is
/// going on and how far: the step and what it has counted while the host builds, the bytes
/// while the game downloads.
struct PreparationProgress: View {
    let preparation: InstallState.Preparation

    var body: some View {
        if preparation.isUnderWay {
            VStack(alignment: .leading, spacing: 3) {
                PreparationBar(fraction: preparation.fraction)
                detail
                    .font(.caption)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
    }

    @ViewBuilder
    private var detail: some View {
        switch preparation {
        case .building(let progress?):
            ViewThatFits(in: .horizontal) {
                Self.joined([progress.stepText, progress.countText, progress.elapsedText])
                Self.joined([Text(buildStep: progress.step.name), progress.countText])
                Text(buildStep: progress.step.name)
            }
        case .downloading(let transfer) where transfer.toDownload > 0:
            Text("\(transfer.downloaded.formatted(.byteCount(style: .file))) of \(transfer.toDownload.formatted(.byteCount(style: .file)))")
        default:
            Text(verbatim: " ")
                .accessibilityHidden(true)
        }
    }

    private static func joined(_ parts: [Text?]) -> Text {
        let parts = parts.compactMap { $0 }
        return parts.dropFirst().reduce(parts.first ?? Text(verbatim: "")) { Text("\($0) · \($1)") }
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

    /// How much of the work in hand is done: of all the host's steps while it builds, each step
    /// counting the same, and of the bytes while the game downloads.
    var fraction: Double? {
        switch self {
        case .building(let progress): progress?.overallFraction
        case .downloading(let transfer): transfer.fraction
        default: nil
        }
    }
}

extension BuildProgress {
    /// The finished steps and the share of the one in hand, over all steps. It never goes back
    /// when a new step starts counting from nothing.
    var overallFraction: Double? {
        guard stepCount > 0 else { return nil }
        return (Double(stepIndex) + min(max(progress?.fraction ?? 0, 0), 1)) / Double(stepCount)
    }

    var stepText: Text {
        Text("Step \(stepIndex + 1) of \(stepCount): \(Text(buildStep: step.name))")
    }

    /// What the step has counted so far, when it counts anything.
    var countText: Text? {
        guard let progress else { return nil }
        if let total = progress.total, total > 0 { return Text("\(progress.done) of \(total)") }
        return progress.done > 0 ? Text(verbatim: progress.done.formatted()) : nil
    }

    /// How long the step has been going, once that is worth saying.
    var elapsedText: Text? {
        elapsed >= .seconds(60) ? Text(verbatim: elapsed.formatted(.units(allowed: [.hours, .minutes], width: .abbreviated))) : nil
    }
}
