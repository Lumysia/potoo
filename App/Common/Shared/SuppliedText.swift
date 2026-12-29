import Foundation
import PotooAppModel
import PotooInterface

enum SuppliedText {
    static func registered(_ english: String) -> String {
        Bundle.main.localizedString(forKey: english, value: english, table: "RegisteredText")
    }

    static func buildStep(_ name: String) -> String {
        guard let match = buildSteps.match(name) else { return name }
        let phrase = Bundle.main.localizedString(forKey: match.phrase, value: match.phrase, table: "BuildSteps")
        return match.values.isEmpty ? phrase : String(format: phrase, arguments: match.values)
    }

    private static let buildSteps = PhraseTable(phrases: rows(of: "BuildSteps"))

    private static func rows(of table: String) -> [String] {
        guard let url = Bundle.main.url(forResource: table, withExtension: "strings", subdirectory: nil, localization: Bundle.main.developmentLocalization),
              let rows = NSDictionary(contentsOf: url) as? [String: String] else { return [] }
        return Array(rows.keys)
    }
}

extension LocalizedText {
    var shown: String { SuppliedText.registered(resolved(for: Locale.preferredLanguages)) }
}
