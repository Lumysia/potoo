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
        let done = amount(progress.done)
        guard let total = progress.total, total > 0 else { return Text(verbatim: done) }
        return totalIsEstimate ? Text("\(done) of about \(amount(total))") : Text("\(done) of \(amount(total))")
    }

    var timeLeftLine: String? {
        guard let stepRemaining, stepRemaining > .seconds(5) else { return nil }
        return String(localized: "About \(stepRemaining.formatted(.units(allowed: [.hours, .minutes, .seconds], width: .abbreviated, maximumUnitCount: 1))) left in this step")
    }

    var timeLeft: Text? {
        timeLeftLine.map { Text(verbatim: $0) }
    }

    var bar: Double? {
        if let overall { return overall }
        guard stepCount > 0 else { return nil }
        return (Double(stepIndex) + (progress?.fraction ?? 0)) / Double(stepCount)
    }

    private func amount(_ value: Int64) -> String {
        countsBytes ? value.formatted(.byteCount(style: .file)) : value.formatted()
    }
}
