import Foundation
import PotooAppModel
import PotooInterface
import SwiftUI

extension HostEntry {
    var text: String {
        switch state {
        case .working(let running, let waiting) where running > 0 && waiting > 0: String(localized: "Building · \(waiting) waiting")
        case .working(let running, _) where running > 0: String(localized: "Building")
        case .working(_, let waiting): String(localized: "\(waiting) waiting")
        case .paused(let waiting) where waiting > 0: String(localized: "Paused while a game plays · \(waiting) waiting")
        case .paused: String(localized: "Paused while a game plays")
        case .ready: String(localized: "Online")
        case .connecting: String(localized: "Connecting…")
        case .offline: String(localized: "Offline")
        }
    }
}

extension BuildSource {
    var isPerson: Bool {
        switch kind {
        case .host, .thisMac: true
        case .asked, .folder: false
        }
    }

    var isAsked: Bool { kind == .asked }

    var isFolder: Bool {
        if case .folder = kind { true } else { false }
    }

    var symbol: String {
        if case .folder = kind { "folder.fill" } else { HostAvatarView.host }
    }

    var detail: String {
        switch kind {
        case .host(let entry): entry.text
        case .thisMac(let entry): String(localized: "This Mac · \(entry.text)")
        case .asked: String(localized: "Waiting for its owner to allow you")
        case .folder(let name, let bytes): String(localized: "Build Folder · \(name) · \(bytes.formatted(.byteCount(style: .file)))")
        }
    }

    var removeTitle: String {
        switch kind {
        case .thisMac: String(localized: "Stop This Mac’s Build Host?")
        case .host, .asked, .folder: String(localized: "Remove “\(name)”?")
        }
    }

    var removeLabel: String {
        switch kind {
        case .host: String(localized: "Remove Build Host")
        case .thisMac: String(localized: "Stop Build Host")
        case .asked: String(localized: "Withdraw Request")
        case .folder: String(localized: "Delete Build Folder")
        }
    }

    var moveAndRemoveLabel: String {
        switch kind {
        case .thisMac: String(localized: "Move Games and Stop")
        case .folder: String(localized: "Move Games and Delete")
        case .host, .asked: String(localized: "Move Games and Remove")
        }
    }

    var effect: String {
        switch kind {
        case .host: String(localized: "It stops building games for you on all your devices.")
        case .thisMac: String(localized: "This Mac stops building games for you and the people you allow.")
        case .asked: String(localized: "Its owner no longer sees your request.")
        case .folder(_, let bytes): String(localized: "Its files are deleted from this device, freeing \(bytes.formatted(.byteCount(style: .file))).")
        }
    }
}

extension SourceRemoval {
    var message: String {
        var sentences = [source.effect]
        if !source.games.isEmpty {
            sentences.append(String(localized: "\(source.games.count) games come from it and stay installed and playable."))
        }
        if !moves.isEmpty {
            sentences.append(String(localized: "\(moves.count) of them can move to another source that has them."))
        }
        return sentences.joined(separator: " ")
    }
}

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
