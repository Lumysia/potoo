import PotooInterface
import Testing

@Suite
struct FoldingTests {
    static func titles(_ rows: [FoldedRow<String>]) -> [String] {
        rows.compactMap { row in
            switch row {
            case .heading(let title), .group(let title, _):
                switch title {
                case .name(let name): name
                case .letters(let first, let last): first == last ? first : "\(first)–\(last)"
                case .moreAmiibo: "more"
                case .others: "others"
                }
            case .item: nil
            }
        }
    }

    @Test
    func aListThatFitsStaysAsItIs() {
        let names = (0..<Folding.limit).map { "Name \(Folding.limit - $0)" }
        #expect(Folding.byName(names) { $0 } == names.map { .item($0) })
        #expect(Folding.list(names, section: { _ in "One" }) { $0 } == names.map { .item($0) })
    }

    @Test
    func groupsAreCutBetweenLettersAndAboutEquallyLarge() {
        let names = "ABCDEFGH".flatMap { letter in (0..<10).map { "\(letter)\("abcdefghij".map(String.init)[$0])" } }
        let rows = Folding.byName(names.shuffled()) { $0 }
        #expect(Self.titles(rows) == ["A–B", "C–D", "E–F", "G–H"])
        #expect(rows.map(\.items.count) == [20, 20, 20, 20])
        #expect(rows.flatMap(\.items) == names)
    }

    @Test
    func aLetterTooLongForOneGroupIsNamedByMoreOfItsNames() {
        let names = "abcdefghijklmnopqrstuvwxyz".flatMap { second in ["M\(second)a", "M\(second)b"] }
        let rows = Folding.byName(names) { $0 }
        #expect(rows.count == 3 && rows.allSatisfy { $0.items.count >= 13 })
        #expect(Self.titles(rows).first?.hasPrefix("M–M") == true)
        #expect(Set(Self.titles(rows)).count == 3)
    }

    @Test
    func equalNamesAreNeverPartedWhateverTheirCaseOrAccents() {
        let same = (0..<30).map { $0.isMultiple(of: 2) ? "Pokémon" : "POKEMON" }
        #expect(Folding.byName(same) { $0 }.allSatisfy { if case .item = $0 { true } else { false } })
        let rows = Folding.byName(same + (0..<10).map { "Zed \($0)" }) { $0 }
        #expect(rows.map(\.items.count) == [30, 10])
    }

    @Test
    func namesWithoutLettersAreFoldedToo() {
        let names = ["无限", "金币", "体力", "移动"].flatMap { name in (0..<10).map { "\(name)\($0)" } }
        let rows = Folding.byName(names) { $0 }
        #expect(rows.map(\.items.count) == [20, 20])
        #expect(Set(rows.flatMap(\.items)) == Set(names))
    }

    @Test
    func sectionsTooSmallForAGroupShareOne() {
        let sections = ["Long": 30, "Short": 8, "Two": 2, "Three": 3]
        let names = sections.keys.sorted().flatMap { section in (0..<sections[section]!).map { "\(section) \(Character(UnicodeScalar(65 + $0 % 26)!))\($0)" } }
        let rows = Folding.list(names, section: { $0.split(separator: " ").first.map(String.init) }) { $0 }
        #expect(Self.titles(rows) == ["Long", "Short", "others"])
        #expect(rows.map(\.items.count) == [30, 8, 5])
        guard case .group(_, let long) = rows[0] else { return #expect(Bool(false)) }
        #expect(long.count == 2)
    }

    @Test
    func whatLeadsHasNoLevelOfItsOwnAndTheRestSharesOneGroup() {
        let names = (0..<60).map { "Name \($0)" }
        let few = Folding.list(names, leading: ({ $0.hasSuffix("7") }, .moreAmiibo), section: { _ in "One" }) { $0 }
        #expect(few.prefix(6) == names.filter { $0.hasSuffix("7") }.map { .item($0) }[...])
        #expect(few.count == 7 && Self.titles(few) == ["more"])

        let section = { (name: String) in name.hasSuffix("3") ? "Two" : "One" }
        let many = Folding.list(names, leading: ({ $0 != "Name 5" }, .moreAmiibo), section: section) { $0 }
        #expect(Self.titles(many) == ["One", "Two", "more"])
        #expect(many.last == .group(.moreAmiibo, [.item("Name 5")]))
        #expect(Self.titles(Folding.list(names, leading: ({ _ in true }, .moreAmiibo), section: section) { $0 }) == ["One", "Two"])
    }
}
