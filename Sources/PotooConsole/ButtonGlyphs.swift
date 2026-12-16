/// Cheat authors write controller buttons with the console font's private characters, which no
/// other font draws. Names shown to the player spell them out instead.
enum ButtonGlyphs {
    static let names: [Character: String] = [
        "\u{E0A0}": "A", "\u{E0A1}": "B", "\u{E0A2}": "X", "\u{E0A3}": "Y",
        "\u{E0A4}": "L", "\u{E0A5}": "R", "\u{E0A6}": "ZL", "\u{E0A7}": "ZR", "\u{E0A8}": "SL", "\u{E0A9}": "SR",
        "\u{E0AF}": "↑", "\u{E0B0}": "↓", "\u{E0B1}": "←", "\u{E0B2}": "→",
        "\u{E0B3}": "+", "\u{E0B4}": "−", "\u{E0EF}": "+", "\u{E0F0}": "−",
        "\u{E0C1}": "L Stick", "\u{E0C2}": "R Stick", "\u{E0C4}": "L Stick", "\u{E0C5}": "R Stick",
    ]

    static func spelledOut(_ text: String) -> String {
        guard text.contains(where: { names[$0] != nil }) else { return text }
        return text.map { names[$0] ?? String($0) }.joined()
    }
}
