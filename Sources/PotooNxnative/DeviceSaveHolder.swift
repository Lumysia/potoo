import Foundation
import PotooInterface

/// Whose device save is in place. Everyone else's waits beside it in a folder of theirs. Each move
/// is written down before it is made, so a change of holder cut short goes on where it stopped.
struct DeviceSaveHolder {
    private struct Note: Codable {
        var holder: String
        var next: String?
        var isParked = false
    }

    private static let shared = "shared"

    let live: URL

    static func name(of person: PersonRef?) -> String {
        person.map(SaveStems.stem) ?? shared
    }

    var isNoted: Bool { FileManager.default.fileExists(atPath: file.path) }

    /// Without a note the save is from before anyone had their own, which makes it `first`'s.
    func isHeld(by holder: String, first: String) throws(Reason) -> Bool {
        if let note = try read() { return note.holder == holder && note.next == nil }
        guard holder == first else { return false }
        try write(Note(holder: holder))
        return true
    }

    func hold(for holder: String, first: String) throws(Reason) {
        var note = try read() ?? Note(holder: first)
        try finish(&note)
        guard note.holder != holder else { return try write(note) }
        note.next = holder
        try write(note)
        try finish(&note)
    }

    private func finish(_ note: inout Note) throws(Reason) {
        guard let next = note.next else { return }
        if !note.isParked {
            try move(from: live, to: place(of: note.holder))
            note.isParked = true
            try write(note)
        }
        try move(from: place(of: next), to: live)
        note = Note(holder: next)
        try write(note)
    }

    private func place(of holder: String) -> URL {
        URL(fileURLWithPath: live.path + "-of", isDirectory: true).appendingPathComponent(holder, isDirectory: true).appendingPathComponent(live.lastPathComponent, isDirectory: true)
    }

    private func move(from source: URL, to target: URL) throws(Reason) {
        let manager = FileManager.default
        do {
            try manager.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            for suffix in SaveCopy.allPieces {
                let from = SaveCopy.piece(suffix, of: source), to = SaveCopy.piece(suffix, of: target)
                guard manager.fileExists(atPath: from.path) else { continue }
                if manager.fileExists(atPath: to.path) { try manager.moveItem(at: to, to: URL(fileURLWithPath: "\(to.path).\(UUID().uuidString)")) }
                try manager.moveItem(at: from, to: to)
            }
        } catch {
            throw Reason(error)
        }
    }

    private var file: URL { URL(fileURLWithPath: live.path + ".holder") }

    private func read() throws(Reason) -> Note? {
        guard isNoted else { return nil }
        do {
            return try JSONDecoder().decode(Note.self, from: Data(contentsOf: file))
        } catch {
            throw Reason.damagedFile.with(["save": "holder"])
        }
    }

    private func write(_ note: Note) throws(Reason) {
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(note).write(to: file, options: .atomic)
        } catch {
            throw Reason(error)
        }
    }
}
