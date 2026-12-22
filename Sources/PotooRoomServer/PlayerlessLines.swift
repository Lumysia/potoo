/// The lines nxroomserver writes that carry no player: what a search asked for, the game sessions
/// joined or made, and which calls the game made and how they were answered. Its other lines name
/// players or quote them and stay out.
enum PlayerlessLines {
    private static let source = "room server: "
    private static let kinds = ["search ", "browse ", "opens gathering ", "island service ", "first call "]

    static func event(from line: String) -> String? {
        guard line.hasPrefix(source) else { return nil }
        let event = line.dropFirst(source.count)
        return kinds.contains(where: event.hasPrefix) ? String(event) : nil
    }
}
