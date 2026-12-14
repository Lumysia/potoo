import PotooAppModel
import PotooInterface
import PotooSettings
import SwiftUI

struct SettingsView: View {
    @State private var model: SettingsModel

    init(model: SettingsModel) {
        _model = State(initialValue: model)
    }

    var body: some View {
        Form {
            if let page = model.page {
                SettingSections(sections: page.sections, model: model)
                if !page.more.isEmpty {
                    Section {
                        NavigationLink("More Settings") {
                            Form { SettingSections(sections: page.more, model: model) }
                                .formStyle(.grouped)
                                .animation(.default, value: model.page)
                                .navigationTitle("More Settings")
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
        .animation(.default, value: model.page)
        .navigationTitle(model.title == nil ? String(localized: "Settings") : String(localized: "Game Settings"))
        .task { await model.follow() }
        .failureAlert($model.failure)
    }
}

private struct SettingSections: View {
    let sections: [SettingsPage.Section]
    let model: SettingsModel

    var body: some View {
        ForEach(sections, id: \.group) { section in
            Section(section.group) {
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
        VStack(alignment: .leading, spacing: 4) {
            editor
            HStack(spacing: 6) {
                Text(row.resolved.layer.source(forGame: model.title != nil))
                if let effect = row.definition.effect.note {
                    Text(verbatim: "·")
                    Text(effect)
                }
                if row.resettable {
                    Spacer()
                    AsyncButton("Reset") { await model.reset(row) }
                        .buttonStyle(.borderless)
                        .font(.footnote)
                }
            }
            .font(.footnote)
            .foregroundStyle(.secondary)
        }
        .contextMenu {
            if row.resettable {
                AsyncButton("Reset", systemImage: "arrow.uturn.backward") { await model.reset(row) }
            }
        }
    }

    private var title: String { row.definition.title.resolved(for: Locale.preferredLanguages) }

    @ViewBuilder
    private var editor: some View {
        switch row.editor {
        case .toggle:
            Toggle(title, isOn: Binding(get: { row.resolved.value == .bool(true) }, set: { set(.bool($0)) }))
        case .choice(let options):
            Picker(title, selection: Binding(get: { row.resolved.value }, set: { set($0) })) {
                ForEach(options, id: \.value) { option in
                    Text(option.title.resolved(for: Locale.preferredLanguages)).tag(option.value)
                }
            }
        case .range(let lower, let upper, let step):
            LabeledContent(title) {
                Stepper(value: Binding(get: { row.resolved.value.number ?? lower }, set: { set(row.resolved.value.replacingNumber(with: $0)) }), in: lower...upper, step: step) {
                    Text((row.resolved.value.number ?? lower).formatted())
                        .monospacedDigit()
                }
            }
        case .text:
            TextField(title, text: Binding(get: { row.resolved.value.string ?? "" }, set: { set(.string($0)) }))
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

private extension SettingLayer {
    func source(forGame: Bool) -> LocalizedStringResource {
        switch self {
        case .registered: "Default"
        case .recommended: "Recommended for this game"
        case .person: forGame ? "Your choice for this game" : "Your choice"
        case .deviceClass: "Your choice for this kind of device"
        case .device: "This device only"
        case .session: "This session only"
        }
    }
}

private extension SettingEffect {
    var note: LocalizedStringResource? {
        switch self {
        case .immediately: nil
        case .nextSession: "Takes effect next time you play"
        case .rebuild: "Takes effect once the game is prepared again"
        }
    }
}
