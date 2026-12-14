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
            if let game = model.game {
                SettingsForm {
                    header(game)
                    friends
                    details(game)
                    Section {
                        if app.services.isAvailable(.workshop) {
                            NavigationLink(value: LibraryDestination.workshop(game.id)) {
                                Label("Workshop", systemImage: "puzzlepiece.extension")
                            }
                        }
                        NavigationLink(value: LibraryDestination.installOptions(game.id)) {
                            Label("Version and Storage", systemImage: "slider.horizontal.3")
                        }
                    }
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
                        app.libraryPath.append(.gameSettings(model.title))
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

    @ViewBuilder
    private var actions: some View {
        HStack {
            if model.game?.install.launch.isAvailable == true {
                AsyncButton {
                    await app.play.play(model.title)
                } label: {
                // Inside a list the icon takes the accent color and vanishes on the blue button, so it is set white here.
                    Label { Text("Play") } icon: { Image(systemName: "play.fill").foregroundStyle(.white) }
                        .padding(.horizontal, 8)
                }
                .buttonStyle(.borderedProminent)
            }
            if model.canInstall {
                AsyncButton("Install") { await model.install() }
                    .buttonStyle(.borderedProminent)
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
        .buttonBorderShape(.capsule)
        .controlSize(.large)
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

private struct FriendRoomRow: View {
    let entry: GameDetailModel.FriendRoomEntry
    let join: () async -> Void

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                PersonNameText(person: entry.room.host)
                    .font(.headline)
                detail
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            AsyncButton("Join", action: join)
                .buttonStyle(.borderedProminent)
                .disabled(!entry.isJoinable)
        }
    }

    @ViewBuilder
    private var detail: some View {
        if let reason = entry.unavailable {
            Text(reason.message)
        } else if let part = entry.mismatch {
            Text(part.message)
        } else {
            switch entry.room.phase {
            case .waiting: Text("Waiting to start · \(entry.room.players) of \(entry.room.capacity) players")
            case .playing: Text("Playing · \(entry.room.players) of \(entry.room.capacity) players")
            }
        }
    }
}
