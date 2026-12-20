import PotooInterface
import SwiftUI

extension TransferProgress {
    var bytesText: Text {
        Text("\(downloaded.formatted(.byteCount(style: .file))) of \(toDownload.formatted(.byteCount(style: .file)))")
    }

    var speedText: Text? {
        guard let bytesPerSecond else { return nil }
        guard bytesPerSecond > 0 else { return Text("Stalled") }
        return Text("\(bytesPerSecond.formatted(.byteCount(style: .file)))/s")
    }

    var timeLeftText: Text? {
        guard let timeLeft else { return nil }
        guard timeLeft >= .seconds(60) else { return Text("Less than a minute left") }
        return Text("About \(timeLeft.formatted(.units(allowed: [.days, .hours, .minutes], width: .abbreviated, maximumUnitCount: 2))) left")
    }

    var timeLeftValue: String? {
        timeLeft?.formatted(.units(allowed: [.days, .hours, .minutes, .seconds], width: .abbreviated, maximumUnitCount: 2))
    }
}
