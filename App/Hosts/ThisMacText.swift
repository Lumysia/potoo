import PotooAppModel
import PotooInterface
import SwiftUI

extension ThisMacHostModel {
    func statusText(since: Bool) -> Text {
        switch state {
        case .off: Text("Stopped")
        case .needsApproval: Text("Waiting for Approval")
        case .on:
            if let started {
                since ? Text("Running since \(started, format: Date.FormatStyle(date: Calendar.current.isDateInToday(started) ? .omitted : .abbreviated, time: .shortened))") : Text("Running")
            } else {
                Text("Not Running")
            }
        }
    }

    var activityText: Text {
        if isPaused {
            Text("Paused while a game plays · \(unfinished.count) waiting")
        } else if let building, waiting > 0 {
            Text("Building \(building.name) · \(waiting) waiting")
        } else if let building {
            Text("Building \(building.name)")
        } else if waiting > 0 {
            Text("\(waiting) waiting")
        } else {
            Text("Idle")
        }
    }
}
