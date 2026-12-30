import PotooAppModel
import PotooInterface
import SwiftUI

struct ReportAction {
    let open: (ReportedItem) -> Void

    func callAsFunction(_ item: ReportedItem) { open(item) }
}

extension EnvironmentValues {
    @Entry var report: ReportAction?
}

extension View {
    func takesReports() -> some View {
        modifier(ReportPresenter())
    }
}

private struct ReportPresenter: ViewModifier {
    @Environment(AppModel.self) private var app
    @State private var reported: ReportedItem?

    func body(content: Content) -> some View {
        content
            .environment(\.report, app.canReport ? ReportAction { reported = $0 } : nil)
            .presentsSheet(item: $reported) { item in
                if let model = app.report(on: item) {
                    ReportView(model: model)
                        .sheetSize()
                }
            }
    }
}

extension Choice {
    static func report(_ item: ReportedItem, with report: ReportAction) -> Choice {
        Choice(id: "report", title: Text("Report"), systemImage: "exclamationmark.bubble") { report(item) }
    }
}

private struct ReportView: View {
    @State var model: ReportModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var hasNoMailApp = false

    private static let reasons: [ReportReason?] = ReportReason.allCases

    var body: some View {
        NavigationStack {
            SettingsForm {
                Section {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(verbatim: model.item.name)
                            .font(.headline)
                        if !model.item.text.isEmpty {
                            Text(verbatim: model.item.text)
                                .lineLimit(6)
                        }
                        if let date = model.item.date {
                            Text(date, format: .dateTime)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .accessibilityElement(children: .combine)
                } footer: {
                    if model.item.hasAttachments {
                        Text("Pictures and files aren’t in the report. You can add them to the mail yourself.")
                    }
                }
                Section("Reason") {
                    Picker("Reason", selection: $model.reason) {
                        ForEach(Self.reasons, id: \.self) { Self.name(of: $0).tag($0) }
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                    .controllerPicker($model.reason, options: Self.reasons, title: Text("Reason"), label: Self.name(of:))
                }
                Section {
                    ProseField(title: "What happened?", text: $model.note)
                        .controllerField()
                }
                Section {
                    if model.canBlock {
                        Toggle("Also Block \(model.item.name)", isOn: $model.alsoBlocks)
                            .controllerFocus { model.alsoBlocks.toggle() }
                    }
                } footer: {
                    Text("Potoo has no server that can see your chats, so a report is a mail you send to Potoo’s makers. You can read and change it before you send it.")
                }
            }
            .navigationTitle(Text("Report"))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                        .controllerFocus(isInBar: true) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Write Mail", action: write)
                        .defaultButton(write)
                        .disabled(model.reason == nil)
                        .controllerFocus(isInBar: true, action: write)
                }
            }
            .failureAlert(model.failure) { model.failure = nil }
            .question(isPresented: $hasNoMailApp) { noMailApp }
        }
    }

    private func write() {
        guard let mail, let url = mail.url else { return }
        openURL(url) { accepted in
            if accepted { finish() } else { hasNoMailApp = true }
        }
    }

    private func finish() {
        Task { if await model.blockIfAsked() { dismiss() } }
    }

    private var noMailApp: ChoiceList {
        ChoiceList(id: "no-mail", title: Text("No Mail App Opened"), message: Text("Copy the report and send it to \(model.address)."), choices: [
            Choice(id: "copy", title: Text("Copy Report")) {
                if let mail { Pasteboard.copy(mail.body, sensitive: false) }
                finish()
            },
        ])
    }

    private var mail: ReportMail? {
        guard let reason = model.reason else { return nil }
        let item = model.item
        let kind = Self.word(for: reason)
        var lines = [String(localized: "Reason: \(kind)"), String(localized: "Person: \(item.name) (\(item.person.rawValue))")]
        if let date = item.date { lines.append(String(localized: "Date: \(date.formatted(.iso8601))")) }
        if !item.text.isEmpty {
            switch item.kind {
            case .person: break
            case .message: lines.append(String(localized: "Message: \(item.text)"))
            case .post: lines.append(String(localized: "Post: \(item.text)"))
            case .comment: lines.append(String(localized: "Comment: \(item.text)"))
            }
        }
        if !model.note.isEmpty { lines += ["", model.note] }
        return ReportMail(to: model.address, subject: String(localized: "Potoo report: \(kind)"), lines: lines)
    }

    private static func name(of reason: ReportReason?) -> Text {
        Text(verbatim: reason.map(word) ?? "")
    }

    private static func word(for reason: ReportReason) -> String {
        switch reason {
        case .spam: String(localized: "Spam")
        case .harassment: String(localized: "Harassment or Bullying")
        case .violence: String(localized: "Hate or Violence")
        case .sexual: String(localized: "Sexual Content")
        case .other: String(localized: "Something Else")
        }
    }
}
