import PotooAppModel
import PotooInterface
import SwiftUI

struct ScoresCard: View {
    let model: ScoresModel
    private static let boardsShown = 2
    private static let scoresShown = 3
    @Environment(AppModel.self) private var app

    var body: some View {
        Section("Scores") {
            if model.played.isEmpty {
                Text("No Scores Yet").foregroundStyle(.secondary)
            }
            boards
            NavigationLink(value: LibraryDestination.scores(model.title)) {
                Label("All Boards", systemImage: "list.number")
            }
            .controllerFocus { app.push(.scores(model.title)) }
        }
    }

    private var boards: some View {
        ForEach(model.played.prefix(Self.boardsShown)) { board in
            VStack(alignment: .leading, spacing: 10) {
                BoardName(board: board)
                    .font(.subheadline.weight(.semibold))
                ForEach(board.ranked.prefix(Self.scoresShown), id: \.score.person) { place in
                    ScoreRow(place: place, unit: board.unit)
                }
            }
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
    }
}

struct ScoresPage: View {
    @State private var model: ScoresModel
    @State private var renaming: ScoreBoard?
    @State private var showsOthers = false

    init(model: ScoresModel) {
        _model = State(initialValue: model)
    }

    var body: some View {
        SettingsForm {
            if model.played.isEmpty, !model.others.isEmpty {
                Section { Text("No Scores Yet").foregroundStyle(.secondary) }
            }
            ForEach(model.played) { BoardSection(board: $0, renaming: $renaming) }
            if !model.others.isEmpty {
                ExpandingRow(title: "Other Boards", isExpanded: $showsOthers)
                if showsOthers {
                    ForEach(model.others) { BoardSection(board: $0, renaming: $renaming) }
                }
            }
        }
        .overlay {
            if model.isLoaded, model.boards.isEmpty {
                ContentUnavailableView("No Scores Yet", systemImage: "list.number", description: Text("When you or a friend sets a score in this game’s online rankings, it appears here."))
            }
        }
        .navigationTitle("Scores")
        .task { await model.follow() }
        .failureAlert($model.failure)
        .presentsSheet(item: $renaming) { board in
            BoardLabelEditor(board: board) { name, order, unit in await model.label(board, name: name, order: order, unit: unit) }
        }
    }
}

private struct BoardSection: View {
    let board: ScoreBoard
    @Binding var renaming: ScoreBoard?

    var body: some View {
        Section {
            if board.scores.isEmpty {
                Text("No Scores Yet").foregroundStyle(.secondary)
            }
            ForEach(board.ranked, id: \.score.person) { place in
                ScoreRow(place: place, unit: board.unit)
            }
        } header: {
            HStack {
                BoardName(board: board)
                Spacer()
                Button("Rename Board", systemImage: "pencil") { renaming = board }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                    .controllerFocus(shape: .circle) { renaming = board }
            }
        } footer: {
            BoardOrigin(board: board)
        }
    }
}

private struct BoardName: View {
    let board: ScoreBoard

    var body: some View {
        Text(verbatim: board.label?.name ?? board.gameTitle)
    }
}

private struct BoardOrigin: View {
    let board: ScoreBoard

    var body: some View {
        if board.label?.name != nil || board.setsOrder {
            VStack(alignment: .leading, spacing: 2) {
                if board.label?.name != nil { Text("Named by you · \(board.gameTitle)") }
                if board.setsOrder { Text("You set which score is best") }
            }
        }
    }
}

private struct ScoreRow: View {
    let place: ScoreBoard.Place
    let unit: ScoreUnit
    @Environment(AppModel.self) private var app
    @Environment(PlayersModel.self) private var players: PlayersModel?

    private var ownName: String? {
        PersonIconView.isMe(place.score.person, in: app) ? players?.active?.name ?? String(localized: "You") : nil
    }

    var body: some View {
        HStack(spacing: 10) {
            Text(place.rank, format: .number)
                .foregroundStyle(.secondary)
                .monospacedDigit()
                .frame(minWidth: 18, alignment: .trailing)
            PersonIconView(person: place.score.person, size: 28)
            Group {
                if let ownName { Text(verbatim: ownName) } else { PersonNameText(person: place.score.person) }
            }
            .lineLimit(1)
            Spacer(minLength: 8)
            Text(verbatim: unit.text(place.score.value))
                .monospacedDigit()
                .fontWeight(place.rank == 1 ? .semibold : .regular)
        }
        .accessibilityElement(children: .combine)
    }
}

struct BoardLabelEditor: View {
    let board: ScoreBoard
    let save: (String, ScoreOrder, ScoreUnit) async -> Void
    @State private var name: String
    @State private var order: ScoreOrder
    @State private var unit: ScoreUnit
    @FocusState private var isNaming: Bool
    @Environment(\.dismiss) private var dismiss

    init(board: ScoreBoard, save: @escaping (String, ScoreOrder, ScoreUnit) async -> Void) {
        self.board = board
        self.save = save
        _name = State(initialValue: board.label?.name ?? "")
        _order = State(initialValue: board.order)
        _unit = State(initialValue: board.unit)
    }

    var body: some View {
        NavigationStack {
            SettingsForm {
                Section {
                    TextField("Name", text: $name, prompt: Text(board.gameTitle))
                        .focused($isNaming)
                        .controllerField($isNaming)
                } footer: {
                    Text("Only you see this name.")
                }
                Section {
                    Picker("Show As", selection: $unit) {
                        ForEach(ScoreUnit.allCases, id: \.self) { $0.name.tag($0) }
                    }
                    .controllerPicker($unit, options: ScoreUnit.allCases, title: Text("Show As")) { $0.name }
                    if let score = board.scores.first {
                        LabeledContent("Preview") {
                            Text(verbatim: unit.text(score.value)).monospacedDigit()
                        }
                    }
                }
                if board.gameOrder == nil {
                    Section {
                        Picker("Best Score", selection: $order) {
                            ForEach(ScoreOrder.allCases, id: \.self) { $0.name.tag($0) }
                        }
                        .controllerPicker($order, options: ScoreOrder.allCases, title: Text("Best Score")) { $0.name }
                    } footer: {
                        Text("This game doesn’t say which score is best.")
                    }
                }
            }
            .navigationTitle("Rename Board")
            .toolbarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", role: .cancel) { dismiss() }
                        .controllerFocus(isInBar: true) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    AsyncButton("Save") {
                        await save(name, order, unit)
                        dismiss()
                    }
                    .defaultButton()
                    .controllerFocus(isInBar: true)
                }
            }
        }
        .onAppear { isNaming = true }
        .inputLayer()
        #if os(macOS)
        .frame(width: 420, height: 380)
        #else
        .presentationDetents([.medium, .large])
        #endif
    }
}

private extension ScoreOrder {
    var name: Text {
        switch self {
        case .highestFirst: Text("Highest")
        case .lowestFirst: Text("Lowest")
        }
    }
}

private extension ScoreUnit {
    var name: Text {
        switch self {
        case .number: Text("Number")
        case .hundredths: Text("Hundredths of a Second")
        case .milliseconds: Text("Milliseconds")
        case .sixtieths: Text("60ths of a Second")
        }
    }
}

private extension ScoreBoard {
    var gameTitle: String { gameName.allSatisfy(\.isNumber) ? String(localized: "Board \(gameName)") : gameName }
    var setsOrder: Bool { gameOrder == nil && label?.order != nil }
}
