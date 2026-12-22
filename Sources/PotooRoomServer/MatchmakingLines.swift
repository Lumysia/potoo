/// The lines nxroomserver writes that carry no player: what a search asked for, and the game
/// session it joined or made. Its other lines name players or quote them and stay out.
enum MatchmakingLines {
    private static let source = "room server: "
    private static let kinds = ["search ", "browse "]

    static func event(from line: String) -> String? {
        guard line.hasPrefix(source) else { return nil }
        let event = line.dropFirst(source.count)
        return kinds.contains(where: event.hasPrefix) ? String(event) : nil
    }
}
