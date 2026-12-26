enum PlayerlessLines {
    private static let source = "room server: "
    private static let kinds = ["search ", "browse ", "opens gathering ", "island service ", "first call ", "match "]

    static func event(from line: String) -> String? {
        guard line.hasPrefix(source) else { return nil }
        let event = line.dropFirst(source.count)
        return kinds.contains(where: event.hasPrefix) ? String(event) : nil
    }
}
