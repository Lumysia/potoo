import Foundation
import PotooInterface

public enum SettingEditor: Hashable, Sendable {
    case toggle
    case choice([SettingOption])
    case range(lower: Double, upper: Double, step: Double)
    case text
    case folder
    case custom(String)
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

public struct SettingsPage: Hashable, Sendable {
    public struct Row: Hashable, Sendable {
        public var definition: SettingDefinition
        public var resolved: ResolvedSetting
        public var editor: SettingEditor
        public var isChanged: Bool
        public var resettable: Bool
    }

    public enum Block: Hashable, Sendable {
        case common
        case more
    }

    public struct Section: Identifiable, Hashable, Sendable {
        public struct ID: Hashable, Sendable {
            public var block: Block
            public var group: String
        }

        public var block: Block
        public var group: String
        public var rows: [Row]

        public var id: ID { ID(block: block, group: group) }
    }

    public var sections: [Section]
    public var more: [Section]

    public static func build(from store: any SettingsStore, for title: TitleID?, editors: Set<String> = []) async -> SettingsPage {
        let definitions = await store.definitions(for: title).filter { $0.scope != .app && (title == nil || $0.scope != .global) }
        var resolved: [SettingID: ResolvedSetting] = [:]
        var changed: Set<SettingID> = []
        for definition in definitions {
            guard let value = await store.value(of: definition.id, for: title) else { continue }
            resolved[definition.id] = value
            guard value.layer > .recommended else { continue }
            if title == nil {
                changed.insert(definition.id)
            } else if let global = await store.value(of: definition.id, for: nil), global.layer <= .recommended || global.value != value.value {
                changed.insert(definition.id)
            }
        }
        var isShown: [SettingID: Bool] = [:]
        var shown: [Row] = []
        var hidden: [Row] = []
        for definition in dependentsUnderParents(definitions) {
            let shows = definition.condition.flatMap { isShown[$0.setting] } ?? definition.isCommon
            isShown[definition.id] = shows
            guard let value = resolved[definition.id], isVisible(definition, given: resolved) else { continue }
            let row = Row(definition: definition, resolved: value, editor: SettingEditor(definition.kind, editors: editors), isChanged: changed.contains(definition.id), resettable: value.layer > .recommended)
            if shows {
                shown.append(row)
            } else {
                hidden.append(row)
            }
        }
        return SettingsPage(sections: sections(shown, in: .common), more: sections(hidden, in: .more))
    }

    public func limited(to settings: Set<SettingID>) -> SettingsPage {
        let rows = (sections + more).flatMap(\.rows).filter { settings.contains($0.definition.id) }
        return SettingsPage(sections: Self.sections(rows, in: .common), more: [])
    }

    private static func dependentsUnderParents(_ definitions: [SettingDefinition]) -> [SettingDefinition] {
        let ids = Set(definitions.map(\.id))
        var children: [SettingID: [SettingDefinition]] = [:]
        var roots: [SettingDefinition] = []
        for definition in definitions {
            if let parent = definition.condition?.setting, parent != definition.id, ids.contains(parent) {
                children[parent, default: []].append(definition)
            } else {
                roots.append(definition)
            }
        }
        var ordered: [SettingDefinition] = []
        var placed: Set<SettingID> = []
        func place(_ definition: SettingDefinition) {
            guard placed.insert(definition.id).inserted else { return }
            ordered.append(definition)
            children[definition.id]?.forEach(place)
        }
        roots.forEach(place)
        definitions.forEach(place)
        return ordered
    }

    private static func isVisible(_ definition: SettingDefinition, given values: [SettingID: ResolvedSetting]) -> Bool {
        guard let condition = definition.condition else { return true }
        guard let value = values[condition.setting]?.value else { return false }
        return condition.values.contains(value)
    }

    private static func sections(_ rows: [Row], in block: Block) -> [Section] {
        var sections: [Section] = []
        for row in rows {
            if let index = sections.firstIndex(where: { $0.group == row.definition.group }) {
                sections[index].rows.append(row)
            } else {
                sections.append(Section(block: block, group: row.definition.group, rows: [row]))
            }
        }
        return sections
    }
}
