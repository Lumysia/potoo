import PotooAppModel
import PotooInterface
import SwiftUI

struct GameDetailView: View {
    @State private var model: GameDetailModel
    @State private var showsTitle = false
    @State private var topInset: CGFloat = 0
    @Environment(AppModel.self) private var app
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.horizontalSizeClass) private var width

    init(model: GameDetailModel) {
        _model = State(initialValue: model)
    }

    var body: some View {
        Group {
            if model.isLoaded, let game = model.game {
                page(game)
                    .onScrollGeometryChange(for: Bool.self) { $0.contentOffset.y + $0.contentInsets.top > 72 } action: { _, scrolledPast in
                        showsTitle = scrolledPast
                    }
            } else if model.isLoaded {
                ContentUnavailableView("Game Not in Library", systemImage: "questionmark.square.dashed")
            } else {
                ProgressView()
            }
        }
        .busyScope()
        .navigationTitle(showsTitle ? model.game?.name ?? "" : "")
        .toolbarTitleDisplayMode(.inline)
        .toolbar {
            if model.game != nil {
                ToolbarItem {
                    Button("Game Settings", systemImage: "gearshape") {
                        app.showGameSettings(model.title)
                    }
                }
            }
        }
        .task { await model.follow() }
        .failureAlert($model.failure)
    }

    private var isWide: Bool { width == .regular }

    /// The game's page, the same on every screen: its art blurred behind the game across the
    /// top, then the rooms friends have open for it while there are any, its details, its scores once anyone has one, and its play record once it has been played.
    private func page(_ game: Game) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: isWide ? 28 : 20) {
                header(game)
                if !model.friendRooms.isEmpty { roomsCard }
                detailsCard(game)
                if !model.scores.played.isEmpty { ScoresCard(model: model.scores) }
                if !model.daysPlayed.isEmpty { PlayRecordCard(model: model) }
            }
            .frame(maxWidth: isWide ? 1080 : .infinity, alignment: .leading)
            .padding(.horizontal, isWide ? 32 : 16)
            .padding(.top, isWide ? 20 : 4)
            .padding(.bottom, 24)
            .frame(maxWidth: .infinity)
            .background(alignment: .top) {
                GameAtmosphere(game: game)
                    .frame(height: 420)
                    .mask {
                        LinearGradient(stops: [.init(color: .black, location: 0), .init(color: .black, location: 0.55), .init(color: .clear, location: 1)], startPoint: .top, endPoint: .bottom)
                    }
                    .offset(y: -topInset)
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.safeAreaInsets.top } action: { topInset = $0 }
    }

    private func header(_ game: Game) -> some View {
        let isStacked = typeSize.isAccessibilitySize
        let side: CGFloat = isWide ? 176 : (isStacked ? 160 : 112)
        let layout = isStacked
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 16))
            : AnyLayout(HStackLayout(alignment: .top, spacing: isWide ? 24 : 16))
        return layout {
            GameCover(game: game)
                .frame(width: side)
                .shadow(color: Theme.shadow.opacity(0.22), radius: 12, y: 5)
            VStack(alignment: .leading, spacing: isWide ? 6 : 4) {
                Text(game.name)
                    .font(isWide ? .largeTitle.bold() : .title2.bold())
                    .lineLimit(isWide ? 3 : 4)
                GameStatus(game: game, isHeader: true)
                    .frame(maxWidth: 420, alignment: .leading)
                failure(of: game)
                Spacer(minLength: isWide ? 14 : 8)
                actions(game)
                if model.canUpdate, let estimate = game.install.update?.estimate {
                    UpdateNote(estimate: estimate)
                        .padding(.top, 4)
                }
            }
            .frame(maxWidth: .infinity, minHeight: isStacked ? nil : side, alignment: .topLeading)
        }
    }

    private var roomsCard: some View {
        GameInfoCard(title: "Friends’ Rooms") {
            DividedRows {
                ForEach(model.friendRooms, id: \.room.pass.room) { entry in
                    FriendRoomRow(entry: entry) { model.failure = await app.play.join(entry.room.pass) }
                }
            }
        }
    }

    private func detailsCard(_ game: Game) -> some View {
        GameInfoCard(title: "Details") {
            if isWide {
                DividedRows {
                    infoGrid(game)
                    storageRow
                }
                .labeledContentStyle(InfoCellLabeledContentStyle())
            } else {
                DividedRows {
                    facts(game)
                    addOns
                    storageRow
                }
                .labeledContentStyle(SpreadLabeledContentStyle())
            }
        }
    }

    private func infoGrid(_ game: Game) -> some View {
        VStack(alignment: .leading, spacing: 18) {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 130), spacing: 24, alignment: .topLeading)], alignment: .leading, spacing: 18) {
                facts(game)
            }
            addOns
        }
    }

    private var storageRow: some View {
        Button {
            app.showGameSettings(model.title, pane: .storage)
        } label: {
            #if os(macOS)
            Label("Version and Storage…", systemImage: "internaldrive")
            #else
            Label("Version and Storage", systemImage: "internaldrive")
            #endif
        }
    }

    @ViewBuilder
    private func failure(of game: Game) -> some View {
        if case .failed(let reason) = game.install.preparation {
            Text(reason.message)
                .font(.footnote)
                .foregroundStyle(Theme.failure)
        }
    }

    /// The game's buttons side by side, or one under another where the column beside the cover is
    /// too narrow for two: squeezed together, a label wraps a letter to a line.
    private func actions(_ game: Game) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack { actionButtons(game) }
            VStack(alignment: .leading) { actionButtons(game) }
        }
        .lineLimit(1)
        .buttonBorderShape(.capsule)
        .controlSize(.large)
    }

    /// The main button first, then what else the game offers. While a preparation runs the main
    /// button is its control and Play waits until it ends, as in every place a game's main
    /// button is shown.
    @ViewBuilder
    private func actionButtons(_ game: Game) -> some View {
        Group {
            switch game.mainAction {
            case .play:
                AsyncButton {
                    await app.play.play(model.title)
                } label: {
                    Label("Play", systemImage: "play.fill")
                        .labelStyle(.titleAndIcon)
                        .padding(.horizontal, 8)
                }
                .buttonStyle(.borderedProminent)
            case .install:
                AsyncButton("Install") { await model.install() }
                    .buttonStyle(.borderedProminent)
            case .stop(let isStoppable):
                Button("Stop", systemImage: "stop.fill") { app.confirmStop(model.title) }
                    .labelStyle(.titleAndIcon)
                    .buttonStyle(.borderedProminent)
                    .disabled(!isStoppable)
            case .view:
                EmptyView()
            }
            if model.canUpdate {
                AsyncButton("Update") { await model.install() }
                    .buttonStyle(.bordered)
            }
            if model.canRetry {
                AsyncButton("Try Again") { await model.install() }
                    .buttonStyle(.borderedProminent)
            }
        }
    }

    @ViewBuilder
    private func facts(_ game: Game) -> some View {
        Group {
            if let source = model.source {
                let version = source.version?.shown ?? String(localized: "Original Release")
                LabeledContent("Version", value: version)
                    .copyable(version)
            }
            if model.playTime >= .seconds(60) {
                LabeledContent("Play Time", value: model.playTime.playedText)
            }
            if let lastPlayed = game.lastPlayed {
                LabeledContent("Last Played") {
                    Text(lastPlayed, format: .relative(presentation: .named))
                }
            }
        }
    }

    @ViewBuilder
    private var addOns: some View {
        if let source = model.source, !source.addOns.isEmpty {
            LabeledContent("Add-ons", value: source.addOns.formatted(.list(type: .and)))
        }
    }
}
