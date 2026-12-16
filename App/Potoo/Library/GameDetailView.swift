import PotooAppModel
import PotooInterface
import SwiftUI

struct GameDetailView: View {
    @State private var model: GameDetailModel
    @State private var isConfirmingCancel = false
    @State private var showsTitle = false
    @Environment(AppModel.self) private var app
    @Environment(\.dynamicTypeSize) private var typeSize

    init(model: GameDetailModel) {
        _model = State(initialValue: model)
    }

    var body: some View {
        Group {
            if model.isLoaded, let game = model.game {
                SettingsForm {
                    header(game)
                    friends
                    details(game)
                    #if os(iOS)
                    Section {
                        NavigationLink(value: LibraryDestination.installOptions(game.id)) {
                            Label("Version and Storage", systemImage: "slider.horizontal.3")
                        }
                    }
                    #endif
                }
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
        .confirmationDialog("Stop Preparing This Game?", isPresented: $isConfirmingCancel, titleVisibility: .visible) {
            AsyncButton("Stop Preparing", role: .destructive) { await model.cancel() }
        } message: {
            Text("Only this device stops. What’s already installed stays as it is.")
        }
    }

    private func header(_ game: Game) -> some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 16))
            : AnyLayout(HStackLayout(alignment: .top, spacing: 16))
        return Section {
            layout {
                GameCover(game: game)
                    .frame(width: typeSize.isAccessibilitySize ? 160 : 112)
                VStack(alignment: .leading, spacing: 4) {
                    Text(game.name)
                        .font(.title2.bold())
                        .lineLimit(4)
                    GameStatus(game: game, isHeader: true)
                    if case .failed(let reason) = game.install.preparation {
                        Text(reason.message)
                            .font(.footnote)
                            .foregroundStyle(.red)
                    }
                    actions
                        .padding(.top, 8)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .listRowBackground(Color.clear)
    }

    /// The game's buttons side by side, or one under another where the column beside the cover is
    /// too narrow for two: squeezed together, a label wraps a letter to a line.
    private var actions: some View {
        ViewThatFits(in: .horizontal) {
            HStack { actionButtons }
            VStack(alignment: .leading) { actionButtons }
        }
        .lineLimit(1)
        .buttonBorderShape(.capsule)
        .controlSize(.large)
    }

    @ViewBuilder
    private var actionButtons: some View {
        Group {
            if model.game?.install.launch.isAvailable == true {
                AsyncButton {
                    await app.play.play(model.title)
                } label: {
                    Label("Play", systemImage: "play.fill")
                        .labelStyle(.titleAndIcon)
                        .padding(.horizontal, 8)
                }
                .buttonStyle(.borderedProminent)
            }
            if model.canInstall {
                AsyncButton("Install") { await model.install() }
                    .buttonStyle(.borderedProminent)
            }
            if model.canUpdate {
                AsyncButton("Update") { await model.install() }
                    .buttonStyle(.bordered)
            }
            if model.canRetry {
                AsyncButton("Try Again") { await model.install() }
                    .buttonStyle(.borderedProminent)
            }
            if model.canCancel {
                Button("Stop", role: .cancel) { isConfirmingCancel = true }
                    .buttonStyle(.bordered)
            }
        }
    }

    @ViewBuilder
    private var friends: some View {
        if model.playsTogether {
            Section("Play with Friends") {
                Button {
                    Task { await app.play.playTogether(model.title) }
                } label: {
                    Label("Play Together", systemImage: "person.2")
                }
                ForEach(model.friendRooms, id: \.room.pass.room) { entry in
                    FriendRoomRow(entry: entry) { model.failure = await app.play.join(entry.room.pass) }
                }
            }
        }
    }

    private func details(_ game: Game) -> some View {
        Section("Details") {
            if let source = model.source {
                let version = source.version?.shown ?? String(localized: "Original Release")
                LabeledContent("Version", value: version)
                    .copyable(version)
                if !source.addOns.isEmpty {
                    LabeledContent("Add-ons", value: source.addOns.formatted(.list(type: .and)))
                }
            }
            if model.playTime >= .seconds(60) {
                LabeledContent("Play Time", value: model.playTime.formatted(.units(allowed: [.hours, .minutes], width: .abbreviated)))
            }
            if let lastPlayed = game.lastPlayed {
                LabeledContent("Last Played") {
                    Text(lastPlayed, format: .relative(presentation: .named))
                }
            }
        }
    }
}
