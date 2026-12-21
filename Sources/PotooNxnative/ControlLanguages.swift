import Foundation

public enum ControlLanguages {
    public static let all: [(name: String, tag: String)] = [
        ("AmericanEnglish", "en-US"), ("BritishEnglish", "en-GB"), ("Japanese", "ja"), ("French", "fr"), ("German", "de"),
        ("LatinAmericanSpanish", "es-419"), ("Spanish", "es"), ("Italian", "it"), ("Dutch", "nl"), ("CanadianFrench", "fr-CA"),
        ("Portuguese", "pt-PT"), ("Russian", "ru"), ("Korean", "ko"), ("TraditionalChinese", "zh-Hant"), ("SimplifiedChinese", "zh-Hans"),
        ("BrazilianPortuguese", "pt-BR"), ("Polish", "pl"), ("Thai", "th"),
    ]

    public static let tags = Dictionary(uniqueKeysWithValues: all.map { ($0.name, $0.tag) })

    static let entrySize = 0x300
    static let nameSize = 0x200
    static let entriesEnd = 0x3000

    static func titles(in control: Data) -> [(tag: String, title: String)] {
        let bytes = [UInt8](control)
        return all.enumerated().compactMap { index, language in
            let start = index * entrySize
            guard start + nameSize <= min(bytes.count, entriesEnd) else { return nil }
            let field = bytes[start..<(start + nameSize)].prefix { $0 != 0 }
            let title = String(decoding: field, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            return title.isEmpty ? nil : (language.tag, title)
        }
    }
}
