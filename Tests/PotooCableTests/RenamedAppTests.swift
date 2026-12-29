import PotooInterface
import Testing

struct RenamedAppTests {
    @Test(arguments: [
        ("io.github.lumysia.potoo.ABCDE12345", true),
        ("io.github.lumysia.potoo", false),
        ("io.github.lumysia.potoos", false),
        ("org.example.lantern", false),
    ])
    func onlyPotooUnderASideloadersNameIsTaken(_ bundle: String, isPotoo: Bool) {
        #expect(CableWantList.isRenamedApp(bundle) == isPotoo)
    }
}
