import Foundation

struct GameCode: Hashable, Sendable {
    let file: URL
    private let changed: Date?
    private let size: Int?

    init(_ file: URL) {
        self.file = file
        let attributes = try? FileManager.default.attributesOfItem(atPath: file.path)
        changed = attributes?[.modificationDate] as? Date
        size = (attributes?[.size] as? NSNumber)?.intValue
    }

    func names(_ name: String) -> Bool {
        guard let code = try? Data(contentsOf: file, options: .alwaysMapped) else { return false }
        return code.range(of: Data(name.utf8)) != nil
    }
}
