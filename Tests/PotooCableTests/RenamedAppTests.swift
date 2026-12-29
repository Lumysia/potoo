import PotooInterface
import Testing

struct RenamedAppTests {
    @Test(arguments: [
        ("io.github.potoo-app.potoo.ABCDE12345", true),
        ("io.github.potoo-app.potoo", false),
        ("io.github.potoo-app.potoos", false),
        ("org.example.lantern", false),
    ])
    func onlyPotooUnderASideloadersNameIsTaken(_ bundle: String, isPotoo: Bool) {
        #expect(CableWantList.isRenamedApp(bundle) == isPotoo)
    }
}
