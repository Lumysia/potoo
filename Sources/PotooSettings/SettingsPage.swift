import Foundation
import PotooInterface

/// How the screen edits one setting, decided from its kind alone.
public enum SettingEditor: Hashable, Sendable {
    case toggle
    case choice([SettingOption])
    case range(lower: Double, upper: Double, step: Double)
    case text
    case folder
    /// A custom kind whose editor is registered under this name.
    case custom(String)
    /// Shown read-only with the reason, such as a custom kind no editor is registered for.
    case readOnly(Reason)

    init(_ kind: SettingKind, editors: Set<String>) {
        switch kind {
        case .toggle: self = .toggle
        case .choice(let options): self = .choice(options)
        case .range(let lower, let upper, let step): self = .range(lower: lower, upper: upper, step: step)
        case .text: self = .text
        case .folder: self = .folder
        case .custom(let name): self = editors.contains(name) ? .custom(name) : .readOnly(Reason.needsNewerApp.with(["editor": name]))
        }
    }
}

/// Everything the settings screen draws, built from registrations alone: no registrant has
/// code on the screen.
public struct SettingsPage: Hashable, Sendable {
    public struct Row: Hashable, Sendable {
        public var definition: SettingDefinition
        public var resolved: ResolvedSetting
        public var editor: SettingEditor
        /// The game's value differs from the global one (game pages only).
        public var changedForGame: Bool
        /// The value comes from a layer the player set, so one tap clears it back to the layer below.
        public var resettable: Bool
    }

    public struct Section: Hashable, Sendable {
        public var group: String
        public var rows: [Row]
    }

    /// Shown at once: the common settings and the ones the player changed, on the global page
    /// from their defaults and on a game's page from the global value.
    public var sections: [Section]
    /// The rest, behind "More".
    public var more: [Section]

    /// Builds the page for a game, or the global page with nil. `editors` names the custom kinds
    /// the app has editors for.
    public static func build(from store: any SettingsStore, for title: TitleID?, editors: Set<String> = []) async -> SettingsPage {
        let definitions = await store.definitions(for: title).filter { title == nil || $0.scope != .global }
        var resolved: [SettingID: ResolvedSetting] = [:]
        var changed: Set<SettingID> = []
        for definition in definitions {
            guard let value = await store.value(of: definition.id, for: title) else { continue }
            resolved[definition.id] = value
            if title != nil, let global = await store.value(of: definition.id, for: nil), global.value != value.value {
                changed.insert(definition.id)
            }
        }
        var shown: [Row] = []
        var hidden: [Row] = []
        for definition in definitions {
            guard let value = resolved[definition.id], isVisible(definition, given: resolved) else { continue }
            let row = Row(definition: definition, resolved: value, editor: SettingEditor(definition.kind, editors: editors), changedForGame: changed.contains(definition.id), resettable: value.layer > .recommended)
            if definition.isCommon || (title == nil ? row.resettable : row.changedForGame) {
                shown.append(row)
            } else {
                hidden.append(row)
            }
        }
        return SettingsPage(sections: sections(shown), more: sections(hidden))
    }

    private static func isVisible(_ definition: SettingDefinition, given values: [SettingID: ResolvedSetting]) -> Bool {
        guard let condition = definition.condition else { return true }
        guard let value = values[condition.setting]?.value else { return false }
        return condition.values.contains(value)
    }

    private static func sections(_ rows: [Row]) -> [Section] {
        var sections: [Section] = []
        for row in rows {
            if let index = sections.firstIndex(where: { $0.group == row.definition.group }) {
                sections[index].rows.append(row)
            } else {
                sections.append(Section(group: row.definition.group, rows: [row]))
            }
        }
        return sections
    }
}
