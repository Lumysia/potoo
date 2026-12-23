import PotooAppModel
import PotooInterface
import SwiftUI

extension View {
    /// Asks what imported files don't say and tells how each import went.
    func saveImports(_ model: SaveImportModel) -> some View {
        modifier(SaveImportPresenter(model: model))
    }
}

private struct SaveImportPresenter: ViewModifier {
    let model: SaveImportModel

    func body(content: Content) -> some View {
        content
            .sheet(item: Binding(get: { model.question }, set: { if $0 == nil, model.question != nil { model.answer(nil) } })) { question in
                SaveImportQuestionView(question: question) { model.answer($0) }
                    .inputLayer()
            }
            .alert("Save Import", isPresented: Binding(get: { model.question == nil && !model.isWorking && !model.outcomes.isEmpty }, set: { if !$0 { model.clearOutcomes() } })) {
                Button("OK") { model.clearOutcomes() }
            } message: {
                Text(model.outcomes.map(\.text).joined(separator: "\n"))
            }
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
                    Button("Import") {
                        answer(SaveImportModel.Answer(title: title, player: question.players.first { $0.id == player }))
                    }
                    .disabled((!question.games.isEmpty && title == nil) || (!question.players.isEmpty && player == nil))
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 380, minHeight: 420)
        #endif
    }
}

private extension SaveImportModel.Outcome {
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
            String(localized: "\(item) could not be imported: \(reason.description)")
        }
    }
}
