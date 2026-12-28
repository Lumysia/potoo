import PotooInterface
import SwiftUI

extension Text {
    init(buildStep name: String) {
        self.init(verbatim: SuppliedText.buildStep(name))
    }
}

extension BuildStanding {
    static func aheadLine(_ ahead: Int) -> String? {
        ahead > 0 ? String(localized: "\(ahead) builds ahead") : nil
    }
}

extension BuildProgress {
    var line: Text {
        var parts: [Text] = []
        if stepCount > 0 { parts.append(Text("Step \(stepIndex + 1) of \(stepCount)")) }
        parts.append(Text(buildStep: step.name))
        if let detail { parts.append(Text(buildStep: detail)) }
        if let counted { parts.append(counted) }
        return parts.dropFirst().reduce(parts[0]) { Text("\($0) · \($1)") }
    }

    var counted: Text? {
        guard let progress else { return nil }
        guard let total = progress.total, total > 0 else { return measured(progress.done).map { Text(verbatim: $0) } }
        guard let whole = measured(total) else {
            return progress.fraction.map { Text(verbatim: $0.formatted(.percent.precision(.fractionLength(0)))) }
        }
        let done = countsBytes ? progress.done.formatted(.byteCount(style: .file)) : progress.done.formatted()
        return totalIsEstimate ? Text("\(done) of about \(whole)") : Text("\(done) of \(whole)")
    }

    var timeLeftLine: String {
        remaining?.leftLine ?? String(localized: "Estimating time left…")
    }

    var timeLeft: Text {
        Text(verbatim: timeLeftLine)
    }

    var bar: Double? {
        if let overall { return overall }
        guard stepCount > 0 else { return nil }
        return (Double(stepIndex) + (progress?.fraction ?? 0)) / Double(stepCount)
    }

    /// An amount with what it counts; nil when the engine doesn't say what that is.
    private func measured(_ amount: Int64) -> String? {
        if countsBytes { return amount.formatted(.byteCount(style: .file)) }
        return unit.map { SuppliedText.buildStep("\(amount.formatted()) \($0)") }
    }
}
