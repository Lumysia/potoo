import PotooAppModel
import PotooInterface
import SwiftUI

/// The best few on a game's boards, with the way to every board in full.
struct ScoresCard: View {
    let model: ScoresModel
    private static let boardsShown = 2
    private static let scoresShown = 3
    @Environment(\.horizontalSizeClass) private var width
    @Environment(AppModel.self) private var app

    var body: some View {
        GameInfoCard(title: "Scores") {
            DividedRows {
                if width == .regular {
                    HStack(alignment: .top, spacing: 32) { boards }
                } else {
                    boards
                }
                NavigationLink(value: LibraryDestination.scores(model.title)) {
                    Label("All Boards", systemImage: "list.number")
                }
                .controllerFocus { app.push(.scores(model.title)) }
            }
        }
    }

    private var boards: some View {
        ForEach(model.played.prefix(Self.boardsShown)) { board in
            VStack(alignment: .leading, spacing: 10) {
                BoardName(board: board)
                    .font(.subheadline.weight(.semibold))
                ForEach(board.ranked.prefix(Self.scoresShown), id: \.score.person) { place in
                    ScoreRow(place: place)
                }
            }
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
    }
}

/// Every board of a game with everyone's best score, and where a board gets its name.
struct ScoresPage: View {
    @State private var model: ScoresModel
    @State private var renaming: ScoreBoard?

    init(model: ScoresModel) {
        _model = State(initialValue: model)
    }

    var body: some View {
        SettingsForm {
            ForEach(model.boards) { board in
                Section {
                    if board.scores.isEmpty {
                        Text("No Scores Yet").foregroundStyle(.secondary)
                    }
                    ForEach(board.ranked, id: \.score.person) { place in
                        ScoreRow(place: place)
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
        .overlay {
            if model.isLoaded, model.boards.isEmpty {
                ContentUnavailableView("No Scores Yet", systemImage: "list.number", description: Text("When you or a friend sets a score in this game’s online rankings, it appears here."))
            }
        }
        .navigationTitle("Scores")
        .task { await model.follow() }
        .failureAlert($model.failure)
        .sheet(item: $renaming) { board in
            BoardLabelEditor(board: board) { name, order in await model.label(board, name: name, order: order) }
        }
    }
}

/// A board's name: what a person called it, else what the game does.
private struct BoardName: View {
    let board: ScoreBoard

    var body: some View {
        if let name = board.label?.name {
            Text(verbatim: name)
        } else {
            Text(board.gameTitle)
        }
    }
}

/// Which part of a board's heading a person set, and who, so nobody takes it for the game's.
private struct BoardOrigin: View {
    let board: ScoreBoard
    @Environment(AppModel.self) private var app

    var body: some View {
        if let person = board.labelledBy, board.label != nil {
            let isMine = PersonIconView.isMe(person, in: app)
            VStack(alignment: .leading, spacing: 2) {
                if board.label?.name != nil {
                    if isMine { Text("Named by you · \(Text(board.gameTitle))") } else { Text("Named by \(name(of: person)) · \(Text(board.gameTitle))") }
                }
                if board.setsOrder {
                    if isMine { Text("You set which score is best") } else { Text("\(Text(verbatim: name(of: person))) set which score is best") }
                }
            }
        }
    }

    private func name(of person: PersonID) -> String { PersonNameText.name(of: person, in: app) }
}

private struct ScoreRow: View {
    let place: ScoreBoard.Place
    @Environment(AppModel.self) private var app

    var body: some View {
        HStack(spacing: 10) {
            Text(place.rank, format: .number)
                .foregroundStyle(.secondary)
                .monospacedDigit()
                .frame(minWidth: 18, alignment: .trailing)
            PersonIconView(person: place.score.person, size: 28)
            Group {
                if PersonIconView.isMe(place.score.person, in: app) { Text("You") } else { PersonNameText(person: place.score.person) }
            }
            .lineLimit(1)
            Spacer(minLength: 8)
            Text(place.score.value, format: .number)
                .monospacedDigit()
                .fontWeight(place.rank == 1 ? .semibold : .regular)
        }
        .accessibilityElement(children: .combine)
    }
}

/// A board's name and, where the game doesn't say, which end of it wins.
struct BoardLabelEditor: View {
    let board: ScoreBoard
    let save: (String, ScoreOrder) async -> Void
    @State private var name: String
    @State private var order: ScoreOrder
    @FocusState private var isNaming: Bool
    @Environment(\.dismiss) private var dismiss

    init(board: ScoreBoard, save: @escaping (String, ScoreOrder) async -> Void) {
        self.board = board
        self.save = save
        _name = State(initialValue: board.label?.name ?? "")
        _order = State(initialValue: board.order)
    }

    var body: some View {
        NavigationStack {
            SettingsForm {
                Section {
                    TextField("Name", text: $name, prompt: Text(board.gameTitle))
                        .focused($isNaming)
                        .controllerField($isNaming)
                } footer: {
                    Text("Games don’t say what their boards are called. Friends you share scores with see the name you give, marked as yours.")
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
                        await save(name, order)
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
        .frame(width: 420, height: 300)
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

private extension ScoreBoard {
    var gameTitle: LocalizedStringResource { "Board \(gameName)" }
    var setsOrder: Bool { gameOrder == nil && label?.order != nil }
}
