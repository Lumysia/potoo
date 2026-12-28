import Foundation
import PotooInterface

enum MenuFile {
    private struct Row: Encodable {
        var heading: String?
        var item: String?
        var menu: String?
        var rows: [Row]?
    }

    static func write<Item>(_ rows: [FoldedRow<Item>], id: (Item) -> String, to file: URL) {
        let isFolded = rows.contains { if case .item = $0 { false } else { true } }
        guard isFolded else {
            try? FileManager.default.removeItem(at: file)
            return
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            let menu = try encoder.encode(rows.map { row($0, id: id) })
            if (try? Data(contentsOf: file)) != menu { try menu.write(to: file, options: .atomic) }
        } catch {
            Log("console").problem("menu=unwritten reason=\(Reason(error).logged)")
        }
    }

    private static func row<Item>(_ row: FoldedRow<Item>, id: (Item) -> String) -> Row {
        switch row {
        case .heading(let title): Row(heading: text(title))
        case .item(let item): Row(item: id(item))
        case .group(let title, let rows): Row(menu: text(title), rows: rows.map { self.row($0, id: id) })
        }
    }

    private static func text(_ title: FoldTitle) -> String {
        switch title {
        case .name(let name): name
        case .letters(let first, let last): first == last ? first : "\(first)–\(last)"
        case .forThisGame: "For This Game"
        case .others: "Others"
        }
    }
}
