import PotooInterface
import SwiftUI

extension TransferProgress {
    var bytesLine: String {
        String(localized: "\(downloaded.formatted(.byteCount(style: .file))) of \(toDownload.formatted(.byteCount(style: .file)))")
    }

    var speedLine: String? {
        guard let bytesPerSecond else { return nil }
        guard bytesPerSecond > 0 else { return String(localized: "Stalled") }
        return String(localized: "\(bytesPerSecond.formatted(.byteCount(style: .file)))/s")
    }

    var timeLeftLine: String? {
        guard let timeLeft else { return nil }
        guard timeLeft >= .seconds(60) else { return String(localized: "Less than a minute left") }
        return String(localized: "About \(timeLeft.formatted(.units(allowed: [.days, .hours, .minutes], width: .abbreviated, maximumUnitCount: 2))) left")
    }

    var timeLeftValue: String? {
        timeLeft?.formatted(.units(allowed: [.days, .hours, .minutes, .seconds], width: .abbreviated, maximumUnitCount: 2))
    }
}

extension InstallState.Preparation {
    /// What is going on, in the words the library, Downloads and the system's progress display share.
    var summary: String {
        switch self {
        case .building(_, paused: .some): String(localized: "Build Host Paused for a Game")
        case .building(.queued(1...), paused: nil): String(localized: "Queued on Build Host")
        case .building: String(localized: "Preparing on Build Host")
        case .downloadable: String(localized: "Ready to Download")
        case .downloading(let transfer) where transfer.waiting?.kind == .directPath: String(localized: "Waiting for a Direct Connection")
        case .downloading(let transfer) where transfer.waiting?.kind == .source: String(localized: "Waiting for the Build Host")
        case .downloading(let transfer):
            if let fraction = transfer.fraction {
                String(localized: "Downloading \(fraction, format: .percent.precision(.fractionLength(0)))")
            } else {
                String(localized: "Downloading")
            }
        case .placing: String(localized: "Installing")
        case .failed: String(localized: "Couldn’t Prepare")
        }
    }

    /// The line the system's progress display carries: the summary, and how fast and how long
    /// while a download moves, how long the host's step needs, or how many builds come first.
    var systemLine: String {
        let more: [String?] = switch self {
        case .building(.running(let progress), paused: nil): [progress.timeLeftLine]
        case .building(.queued(let ahead), _): [BuildStanding.aheadLine(ahead)]
        case .downloading(let transfer): [transfer.speedLine, transfer.timeLeftLine]
        default: []
        }
        return ([summary] + more.compactMap { $0 }).joined(separator: " · ")
    }
}
