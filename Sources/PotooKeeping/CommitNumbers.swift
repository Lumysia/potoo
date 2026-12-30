import Foundation
import PotooInterface

struct CommitNumbers: Sendable {
    let file: URL

    init(_ titleFolder: URL) {
        file = titleFolder.appendingPathComponent("last-commit.json")
    }

    func last() throws(Reason) -> Int {
        guard FileManager.default.fileExists(atPath: file.path) else { return 0 }
        guard let data = try? Data(contentsOf: file), let number = try? JSONDecoder().decode(Int.self, from: data) else {
            throw Reason.damagedFile.with(["file": "last-commit"])
        }
        return number
    }

    func record(_ number: Int) throws(Reason) {
        guard number > (try last()) else { return }
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(number).write(to: file, options: .atomic)
        } catch {
            throw Reason(error)
        }
    }
}
