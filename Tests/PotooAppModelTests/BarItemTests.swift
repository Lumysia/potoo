import PotooAppModel
import Testing

struct BarItemTests {
    @Test func noTwoBarItemsLookAlike() {
        let symbols = BarItem.allCases.map(\.symbol)
        #expect(Set(symbols).count == symbols.count)
    }
}
