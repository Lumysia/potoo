import Foundation

enum StartCopies {
    static func find(beside save: URL, hash: String) -> URL? {
        let backups = URL(fileURLWithPath: save.path + "-backups", isDirectory: true)
        let names = (try? FileManager.default.contentsOfDirectory(atPath: backups.path)) ?? []
        let matching = names.compactMap { name -> (key: Order, url: URL)? in
            guard let order = Order(name) else { return nil }
            let copy = backups.appendingPathComponent(name, isDirectory: true)
            guard recorded(in: copy) == hash else { return nil }
            return (order, copy)
        }
        return matching.max { $0.key < $1.key }?.url
    }

    private static func recorded(in copy: URL) -> String? {
        guard let text = try? String(contentsOf: copy.appendingPathComponent(".hash"), encoding: .utf8) else { return nil }
        return text.split(whereSeparator: { $0 == "\t" || $0 == "\n" }).first.map(String.init)
    }

    struct Order: Comparable {
        let stamp: String
        let collision: Int

        init?(_ name: String) {
            let parts = name.split(separator: " ")
            guard parts.count == 3 || parts.count == 4, parts[2] == "start", parts[0].count == 10, parts[1].count == 8 else { return nil }
            stamp = "\(parts[0]) \(parts[1])"
            guard parts.count == 4 else {
                collision = 1
                return
            }
            guard let number = Int(parts[3]) else { return nil }
            collision = number
        }

        static func < (lhs: Order, rhs: Order) -> Bool {
            (lhs.stamp, lhs.collision) < (rhs.stamp, rhs.collision)
        }
    }
}
