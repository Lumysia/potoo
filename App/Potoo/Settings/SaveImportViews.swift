import PotooAppModel
import PotooInterface
import SwiftUI

extension View {
    func saveImports(_ model: SaveImportModel) -> some View {
        modifier(SaveImportPresenter(model: model))
    }
}

private struct SaveImportPresenter: ViewModifier {
    let model: SaveImportModel

    func body(content: Content) -> some View {
        content
            .presentsSheet(item: Binding(get: { model.question }, set: { if $0 == nil, model.question != nil { model.answer(nil) } })) { question in
                SaveImportQuestionView(question: question) { model.answer($0) }
                    .inputLayer()
            }
            .question(model.question == nil && !model.isWorking && !model.outcomes.isEmpty ? outcomes : nil, style: .alert) { model.clearOutcomes() }
    }

    private var outcomes: ChoiceList {
        let errors = model.outcomes.compactMap(\.error)
        return ChoiceList(id: "save-import", title: Text("Save Import"), message: Text(verbatim: model.outcomes.map { [$0.text, $0.error].compactMap(\.self).joined(separator: "\n") }.joined(separator: "\n")), choices: errors.isEmpty ? [] : [.copyError(errors.joined(separator: "\n"))], startsOnCancel: true, cancelTitle: Text("OK"))
    }
}

private struct SaveImportQuestionView: View {
    let question: SaveImportModel.Question
    let answer: (SaveImportModel.Answer?) -> Void
    @State private var title: TitleID?
    @State private var player: PlayerID?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text(verbatim: question.item)
                        .foregroundStyle(.secondary)
                }
                if !question.games.isEmpty {
                    Section("Which game is this save for?") {
                        Picker("Game", selection: $title) {
                            ForEach(question.games, id: \.title) { game in
                                Text(verbatim: game.name.resolved()).tag(Optional(game.title))
                            }
                        }
                        .pickerStyle(.inline)
                        .labelsHidden()
                        .controllerPicker($title, options: question.games.map { Optional($0.title) }, title: Text("Which game is this save for?")) { title in
                            Text(verbatim: question.games.first { $0.title == title }?.name.resolved() ?? "")
                        }
                    }
                }
                if !question.players.isEmpty {
                    Section("Whose save is this?") {
                        Picker("Player", selection: $player) {
                            ForEach(question.players, id: \.id) { candidate in
                                Text(verbatim: candidate.name).tag(Optional(candidate.id))
                            }
                        }
                        .pickerStyle(.inline)
                        .labelsHidden()
                        .controllerPicker($player, options: question.players.map { Optional($0.id) }, title: Text("Whose save is this?")) { id in
                            Text(verbatim: question.players.first { $0.id == id }?.name ?? "")
                        }
                    }
                }
            }
            .formStyle(.grouped)
            .navigationTitle("Import Save")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { answer(nil) }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Import", action: importSave)
                        .controllerFocus(isInBar: true, action: importSave)
                        .disabled((!question.games.isEmpty && title == nil) || (!question.players.isEmpty && player == nil))
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 380, minHeight: 420)
        #endif
    }

    private func importSave() {
        answer(SaveImportModel.Answer(title: title, player: question.players.first { $0.id == player }))
    }
}

private extension SaveImportModel.Outcome {
    /// The words of the system or program that failed.
    var error: String? {
        if case .failed(_, let reason) = self { reason.details["error"] } else { nil }
    }

    var text: String {
        switch self {
        case .imported(let game, let player):
            String(localized: "\(game): imported for \(player).")
        case .alreadyIn(let game, let player):
            String(localized: "\(game): \(player) already has this save.")
        case .waitsForGame(let game):
            String(localized: "\(game) is running. The save goes in once you quit the game.")
        case .noSave(let item):
            String(localized: "No save found in \(item).")
        case .skipped(let item):
            String(localized: "\(item) was not imported.")
        case .failed(let item, let reason):
            String(localized: "\(item) could not be imported: \(String(localized: reason.message))")
        }
    }
}
