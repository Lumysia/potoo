import Foundation

struct CommitNumbers: Sendable {
    let file: URL

    init(_ titleFolder: URL) {
        file = titleFolder.appendingPathComponent("last-commit.json")
    }

    var last: Int {
        guard let data = try? Data(contentsOf: file) else { return 0 }
        return (try? JSONDecoder().decode(Int.self, from: data)) ?? 0
    }

    func record(_ number: Int) {
        guard number > last else { return }
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(number).write(to: file, options: .atomic)
    }
}
