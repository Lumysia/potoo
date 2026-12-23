import PotooAppModel
import PotooInterface
import PotooSettings
import SwiftUI

struct SettingsView: View {
    @State private var model: SettingsModel
    @State private var showsMore = false
    private let showsTools: Bool

    /// - Parameter showsTools: Whether the page links to the game's mods, cheats and amiibo and
    ///   follows the running game for them. A place that has those beside the settings, as the
    ///   Mac's sheet does, passes `false` and does that itself.
    init(model: SettingsModel, showsTools: Bool = true) {
        _model = State(initialValue: model)
        self.showsTools = showsTools
    }

    private var title: String {
        if model.live != nil { String(localized: "Adjustments") } else if model.title == nil { String(localized: "Settings") } else { String(localized: "Game Settings") }
    }

    var body: some View {
        SettingsForm {
            if let page = model.page {
                SettingSections(sections: page.sections, model: model)
                if !page.more.isEmpty {
                    MoreSettingsRow(isExpanded: $showsMore)
                    if showsMore {
                        SettingSections(sections: page.more, model: model)
                    }
                }
                if showsTools, model.mods != nil || model.cheats != nil || model.amiibo != nil || model.valueSearch != nil {
                    Section {
                        if let saves = model.saves {
                            PageLink("Saves") { SavesView(model: saves) }
                        }
                        if let mods = model.mods {
                            PageLink("Mods") { ModsView(model: mods) }
                        }
                        if let cheats = model.cheats {
                            PageLink("Cheats") { CheatsView(model: cheats) }
                        }
                        if let search = model.valueSearch {
                            PageLink("Find a Value") { ValueSearchView(model: search) }
                        }
                        if let amiibo = model.amiibo {
                            PageLink("amiibo") { AmiiboView(model: amiibo) }
                        }
                    }
                }
                PendingEffect(model: model)
            }
        }
        .animation(.default, value: model.page)
        .navigationTitle(title)
        .task { await model.follow() }
        .task { if showsTools { await model.followSession() } }
        .failureAlert($model.failure)
    }
}

private struct MoreSettingsRow: View {
    @Binding var isExpanded: Bool

    var body: some View {
        Section {
            Button(action: toggle) {
                HStack {
                    Text("More Settings")
                    Spacer()
                    Image(systemName: "chevron.forward")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .rotationEffect(.degrees(isExpanded ? 90 : 0))
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .controllerFocus(action: toggle)
            .accessibilityValue(isExpanded ? Text("Expanded") : Text("Collapsed"))
        }
    }

    private func toggle() {
        withAnimation { isExpanded.toggle() }
    }
}

private struct PendingEffect: View {
    let model: SettingsModel

    var body: some View {
        if let note = model.pendingEffect?.note {
            Section {
            } footer: {
                Text(note)
            }
        }
    }
}

private struct SettingSections: View {
    let sections: [SettingsPage.Section]
    let model: SettingsModel

    var body: some View {
        ForEach(sections, id: \.group) { section in
            Section(SuppliedText.registered(section.group)) {
                ForEach(section.rows, id: \.definition.id) { row in
                    SettingRow(row: row, model: model)
                }
            }
        }
    }
}

private struct SettingRow: View {
    let row: SettingsPage.Row
    let model: SettingsModel

    var body: some View {
        editor
            .rowActions(title: Text(title), actions)
    }

    private var title: String { row.definition.title.shown }

    private var actions: [Choice] {
        guard row.resettable else { return [] }
        return [Choice(id: "reset", title: Text("Reset"), systemImage: "arrow.uturn.backward") { Task { await model.reset(row) } }]
    }

    @ViewBuilder
    private var editor: some View {
        switch row.editor {
        case .toggle:
            Toggle(title, isOn: Binding(get: { row.resolved.value == .bool(true) }, set: { set(.bool($0)) }))
        case .choice(let options):
            let selection = Binding(get: { row.resolved.value }, set: { set($0) })
            Picker(title, selection: selection) {
                ForEach(options, id: \.value) { option in
                    Text(option.title.shown).tag(option.value)
                }
            }
            .controllerPicker(selection, options: options.map(\.value), title: Text(title)) { value in
                Text(options.first { $0.value == value }?.title.shown ?? "")
            }
        case .range(let lower, let upper, let step):
            let value = Binding(get: { row.resolved.value.number ?? lower }, set: { set(row.resolved.value.replacingNumber(with: $0)) })
            LabeledContent(title) {
                Stepper(value: value, in: lower...upper, step: step) {
                    Text(value.wrappedValue.formatted())
                        .monospacedDigit()
                }
            }
            .controllerStepper(value, in: lower...upper, step: step)
        case .text:
            TextField(title, text: Binding(get: { row.resolved.value.string ?? "" }, set: { set(.string($0)) }))
                .controllerField()
        case .folder, .custom:
            LabeledContent(title, value: row.resolved.value.string ?? "")
        case .readOnly(let reason):
            LabeledContent(title) { Text(reason.message) }
        }
    }

    private func set(_ value: SettingValue) {
        Task { await model.set(row, to: value) }
    }
}

private extension SettingValue {
    var number: Double? {
        switch self {
        case .int(let value): Double(value)
        case .double(let value): value
        default: nil
        }
    }

    var string: String? {
        if case .string(let value) = self { value } else { nil }
    }

    func replacingNumber(with number: Double) -> SettingValue {
        if case .int = self { .int(Int(number.rounded())) } else { .double(number) }
    }
}

private extension SettingEffect {
    var note: LocalizedStringResource? {
        switch self {
        case .immediately: nil
        case .nextSession: "Changes take effect next time you play."
        case .rebuild: "Changes take effect once the game is prepared again."
        }
    }
}
