import Foundation

public enum ControlLanguages {
    public static let all: [(name: String, tag: String)] = [
        ("AmericanEnglish", "en-US"), ("BritishEnglish", "en-GB"), ("Japanese", "ja"), ("French", "fr"), ("German", "de"),
        ("LatinAmericanSpanish", "es-419"), ("Spanish", "es"), ("Italian", "it"), ("Dutch", "nl"), ("CanadianFrench", "fr-CA"),
        ("Portuguese", "pt-PT"), ("Russian", "ru"), ("Korean", "ko"), ("TraditionalChinese", "zh-Hant"), ("SimplifiedChinese", "zh-Hans"),
        ("BrazilianPortuguese", "pt-BR"), ("Polish", "pl"), ("Thai", "th"),
    ]

    public static let tags = Dictionary(uniqueKeysWithValues: all.map { ($0.name, $0.tag) })
}
