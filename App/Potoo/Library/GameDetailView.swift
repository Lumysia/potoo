import PotooAppModel
import PotooInterface
import SwiftUI

struct GameDetailView: View {
    @State private var model: GameDetailModel
    @State private var isConfirmingCancel = false
    @Environment(AppModel.self) private var app

    init(model: GameDetailModel) {
        _model = State(initialValue: model)
    }

    var body: some View {
        Group {
            if let game = model.game {
                SettingsForm {
                    header(game)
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
            } else if model.isLoaded {
                ContentUnavailableView("Game Not in Library", systemImage: "questionmark.square.dashed")
            } else {
                ProgressView()
            }
        }
        .busyScope()
        .navigationTitle(model.game?.name ?? "")
        .toolbarTitleDisplayMode(.inline)
        .toolbar {
            if model.game != nil {
                ToolbarItem {
                    NavigationLink(value: LibraryDestination.gameSettings(model.title)) {
                        Label("Game Settings", systemImage: "gearshape")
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
        Section {
            HStack(alignment: .top, spacing: 16) {
                GameCover(game: game)
                    .frame(width: 96)
                VStack(alignment: .leading, spacing: 6) {
                    Text(game.name)
                        .font(.title2.bold())
                    GameStatus(game: game)
                    if case .failed(let reason) = game.install.preparation {
                        Text(reason.message)
                            .font(.footnote)
                            .foregroundStyle(.red)
                    }
                    actions
                        .padding(.top, 4)
                }
            }
            .padding(.vertical, 4)
        }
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
            if model.canRollBack {
                AsyncButton("Use Previous Version") { await model.rollBack() }
                    .buttonStyle(.bordered)
            }
        }
        .controlSize(.regular)
    }

    private func details(_ game: Game) -> some View {
        Section("Details") {
            if let source = model.source {
                LabeledContent("Version", value: source.version ?? String(localized: "Original Release"))
                    .copyable(source.version ?? String(localized: "Original Release"))
                if !source.addOns.isEmpty {
                    LabeledContent("Add-ons", value: source.addOns.formatted(.list(type: .and)))
                }
                LabeledContent("Build Host") {
                    HStack {
                        Text(source.hostName)
                        if !source.isHostOnline {
                            Text("Offline").foregroundStyle(.secondary)
                        }
                    }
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
