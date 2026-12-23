import Foundation

/// Text in several languages, keyed by BCP 47 tag: what a game or a mod's author wrote. The app's
/// own settings and an engine's are plain English, which the app shows through its `RegisteredText`
/// catalog.
public struct LocalizedText: Codable, Hashable, Sendable, ExpressibleByStringLiteral {
    public var values: [String: String]

    public init(_ values: [String: String]) {
        self.values = values
    }

    public init(stringLiteral value: String) {
        self.values = ["en": value]
    }

    /// The text to show someone who reads `preferredLanguages`, by `bestMatch(for:)`.
    public func resolved(for preferredLanguages: [String] = Locale.preferredLanguages) -> String {
        values.bestMatch(for: preferredLanguages) ?? ""
    }
}

extension Dictionary where Key == String {
    /// The value, among those keyed by BCP 47 tag, for someone who reads `languages` (most
    /// preferred first). For the first of them there is in the same script: its region's, else
    /// that of the language's main region, else any of that language, else the one tagged with the
    /// language alone; with none of them, the same for American English, else any.
    public func bestMatch(for languages: [String]) -> Value? {
        let offered = keys.sorted { ($1.count, $0) < ($0.count, $1) }.map { ($0, LanguageTag($0)) }
        for wanted in (languages + ["en-US"]).map(LanguageTag.init) {
            let same = offered.filter { $0.1.language == wanted.language && $0.1.script == wanted.script }
            let home = LanguageTag(wanted.language).region
            if let tag = same.first(where: { $0.1.region == wanted.region }) ?? same.first(where: { $0.1.region == home }) ?? same.first {
                return self[tag.0]
            }
            if let value = self[wanted.language] { return value }
        }
        return keys.min().flatMap { self[$0] }
    }
}

/// A BCP-47 tag with its likely script and region filled in (`zh-TW` is `zh-Hant-TW`).
private struct LanguageTag {
    let language: String
    let script: String?
    let region: String?

    init(_ tag: String) {
        let full = Locale.Language(identifier: tag).maximalIdentifier
        let parts = Locale.Language(identifier: full)
        language = parts.languageCode?.identifier ?? tag.lowercased()
        script = parts.script?.identifier
        region = parts.region?.identifier
    }
}
