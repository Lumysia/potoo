import PotooInterface
import Testing

struct LocalizedTextTests {
    @Test(arguments: [
        (["zh-Hans-CN", "en"], "简体"),
        (["zh-Hant-TW", "en"], "中文"),
        (["ja-JP", "zh-Hans-CN"], "简体"),
        (["fr-FR"], "English"),
    ])
    func usesTheClosestLanguage(preferred: [String], expected: String) {
        let text = LocalizedText(["en": "English", "zh": "中文", "zh-Hans": "简体"])
        #expect(text.resolved(for: preferred) == expected)
    }
}
