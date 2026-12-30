import PotooAppModel
import PotooInterface
import SwiftUI

struct GameDetailView: View {
    @State private var model: GameDetailModel
    @State private var showsTitle = false
    @State private var getting: GameOffer?
    @State private var confirmingMod: WorkshopItem?
    @Environment(AppModel.self) private var app
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.horizontalSizeClass) private var width
    @Environment(\.verticalSizeClass) private var height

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
        .task { await model.follow() }
        .failureAlert($model.failure)
        .presentsSheet(item: $getting) { offer in
            GetGameSheet(offer: offer) { plan in await model.get(plan) }.sheetSize()
        }
        .confirmsModRebuild($confirmingMod, model: model.mods)
    }

    private var isWide: Bool { width == .regular }
    private var isBeside: Bool { height == .compact && !typeSize.isAccessibilitySize }
    private static let besideWidth: CGFloat = 260

    private func showSettings() {
        app.showGameSettings(model.title)
    }

    private func showStorage() {
        app.showGameSettings(model.title, pane: .storage)
    }

    private func showSaves() {
        app.showGameSettings(model.title, pane: .saves)
    }

    private func showMods() {
        app.showGameSettings(model.title, pane: .mods)
    }

    private func page(_ game: Game) -> some View {
        Group {
            if isBeside {
                HStack(alignment: .top, spacing: 0) {
                    ScrollView {
                        header(game)
                            .padding([.leading, .vertical], 20)
                    }
                    .frame(width: Self.besideWidth)
                    SettingsForm {
                        cardSections(game)
                    }
                }
            } else {
                SettingsForm {
                    Section {
                        header(game)
                            .listRowBackground(Color.clear)
                            .listRowInsets(EdgeInsets())
                    }
                    cardSections(game)
                }
            }
        }
        .scrollContentBackground(.hidden)
        .environment(\.isOnGlass, true)
        .background {
            GameAtmosphere(game: game)
                .ignoresSafeArea()
        }
    }

    @ViewBuilder
    private func cardSections(_ game: Game) -> some View {
        if model.isOnDevice { savesCard }
        if !model.friendRooms.isEmpty { roomsCard }
        detailsCard(game)
        addOnsCard
        if model.isOnDevice, model.mods.usesMods(model.game?.install.current?.engine) { modsCard }
        if !model.scores.boards.isEmpty { ScoresCard(model: model.scores) }
        if !model.daysPlayed.isEmpty { PlayRecordCard(model: model) }
        if model.isInLibrary { settingsCard }
    }

    private func header(_ game: Game) -> some View {
        let isWide = self.isWide && !isBeside
        let isStacked = typeSize.isAccessibilitySize || isBeside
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
        Section("Friends’ Rooms") {
            ForEach(model.friendRooms, id: \.room.pass.room) { entry in
                FriendRoomRow(entry: entry) { model.failure = await app.play.join(entry.room.pass, as: model.title) }
            }
        }
    }

    private func detailsCard(_ game: Game) -> some View {
        Section("Details") {
            facts(game)
            if let download = model.download {
                LabeledContent("Download Size") {
                    Text(download, format: .byteCount(style: .file))
                }
            }
            if model.isInLibrary { storageRow }
        }
    }

    private var storageRow: some View {
        Button(action: showStorage) {
            #if os(macOS)
            Label("Version and Storage…", systemImage: "internaldrive")
            #else
            Label("Version and Storage", systemImage: "internaldrive")
            #endif
        }
        .controllerFocus(action: showStorage)
    }

    @ViewBuilder
    private func failure(of game: Game) -> some View {
        if case .failed(let reason) = game.install.preparation {
            Text(reason.message)
                .font(.footnote)
                .foregroundStyle(Theme.failure)
        } else if let reason = blocker(of: game) {
            Text(reason.message)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func blocker(of game: Game) -> Reason? {
        game.isInstalled && game.install.preparation == nil ? game.install.blocked : nil
    }

    private func setUpSigning() {
        app.present(.gameSigning)
    }

    private func actions(_ game: Game) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack { actionButtons(game) }
            VStack(alignment: .leading) { actionButtons(game) }
        }
        .lineLimit(1)
        .buttonBorderShape(.capsule)
        .controlSize(.large)
    }

    private func stop() {
        app.confirmStop(model.title)
    }

    private func get() {
        getting = model.offer
    }

    @ViewBuilder
    private func actionButtons(_ game: Game) -> some View {
        Group {
            if model.offer != nil {
                Button(action: get) {
                    Text("Get").padding(.horizontal, 8)
                }
                .buttonStyle(.borderedProminent)
                .controllerFocus(isDefault: true, shape: .capsule, action: get)
                .accessibilityLabel(Text("Get \(game.name)"))
            } else {
                mainButton(game)
            }
            if app.gameSigning != nil, blocker(of: game)?.asksForCertificate == true {
                Button("Set Up Game Signing", action: setUpSigning)
                    .buttonStyle(.borderedProminent)
                    .controllerFocus(isDefault: true, shape: .capsule, action: setUpSigning)
            }
            if model.canUpdate {
                AsyncButton("Update") { await model.install() }
                    .secondaryButton()
                    .controllerFocus(shape: .capsule)
            }
            if model.canRetry {
                AsyncButton("Try Again") { await model.install() }
                    .buttonStyle(.borderedProminent)
                    .controllerFocus(shape: .capsule)
            }
        }
    }

    @ViewBuilder
    private func mainButton(_ game: Game) -> some View {
        let action = game.mainAction(now: app.play.now)
        switch action {
        case .play:
            mainButton(action) { await app.play.play(model.title) }
        case .install:
            AsyncButton("Install") { await model.install() }
                .buttonStyle(.borderedProminent)
                .controllerFocus(isDefault: true, shape: .capsule)
        case .stop(let isStoppable):
            Button("Stop", systemImage: "stop.fill", action: stop)
                .labelStyle(.titleAndIcon)
                .buttonStyle(.borderedProminent)
                .controllerFocus(isDefault: true, shape: .capsule, action: stop)
                .disabled(!isStoppable)
        case .starting:
            Button {} label: {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(action.label)
                }
            }
            .buttonStyle(.borderedProminent)
            .disabled(true)
        case .bringForward:
            mainButton(action) { await app.play.bringForward() }
        case .showRoom(let room):
            mainButton(action) { await app.play.showRoom(room) }
        case .view:
            EmptyView()
        }
    }

    private func mainButton(_ action: Game.MainAction, perform: @escaping () async -> Void) -> some View {
        AsyncButton(action: perform) {
            Label(action.label, systemImage: action.symbol)
                .labelStyle(.titleAndIcon)
                .padding(.horizontal, 8)
        }
        .buttonStyle(.borderedProminent)
        .controllerFocus(isDefault: true, shape: .capsule)
    }

    @ViewBuilder
    private func facts(_ game: Game) -> some View {
        Group {
            if let platform = app.library.platformName(of: model.title) {
                LabeledContent("Platform", value: platform)
            }
            if let release = model.source?.release {
                let version = switch release {
                case .original: String(localized: "Original Release")
                case .version(let version): version.shown
                }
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
    private var addOnsCard: some View {
        if let source = model.source, !source.addOns.isEmpty {
            Section("Add-ons") {
                ForEach(Array(source.addOns.enumerated()), id: \.offset) { _, name in
                    Text(verbatim: name)
                }
            }
        }
    }

    @ViewBuilder
    private var savesCard: some View {
        let saves = model.saves.saves, place = app.saveSync?.syncedPlaceName
        ForEach(saves) { save in
            Section(Self.header(of: save, isOnly: saves.count == 1)) {
                if save.isLoading {
                    SaveLoadingRow()
                    SaveCopyLoadingRow(title: Text("This Device"))
                    if let place { SaveCopyLoadingRow(title: Text(verbatim: place)) }
                } else if let standing = save.standing {
                    SaveStandingRows(standing: standing, sync: app.saveSync, holder: model.saves.holder)
                    SaveCopyRow(title: Text("This Device"), version: standing.local, thisDevice: model.saves.thisDevice)
                    if standing.cloud != nil {
                        SaveCopyRow(title: Text(verbatim: (app.saveSync?.choice).placeName), version: standing.cloudCopy, thisDevice: model.saves.thisDevice, isDamaged: standing.isCloudDamaged)
                    }
                }
                if save.id == saves.last?.id { savesRow }
            }
        }
    }

    private static func header(of save: SavesModel.Save, isOnly: Bool) -> LocalizedStringKey {
        if isOnly { "Saves" } else if save.part.kind == .device { "Shared Save" } else { "Your Save" }
    }

    private var settingsCard: some View {
        Section {
            Button(action: showSettings) {
                #if os(macOS)
                Label("Game Settings…", systemImage: "gearshape")
                #else
                Label("Game Settings", systemImage: "gearshape")
                #endif
            }
            .controllerFocus(action: showSettings)
        }
    }

    private var savesRow: some View {
        Button(action: showSaves) {
            #if os(macOS)
            Label("Saves and Backups…", systemImage: "clock.arrow.circlepath")
            #else
            Label("Saves and Backups", systemImage: "clock.arrow.circlepath")
            #endif
        }
        .controllerFocus(action: showSaves)
    }

    private var modsCard: some View {
        Section("Mods") {
            let mods = model.mods.applied(by: model.game?.install.current?.engine)
            if mods.isEmpty {
                Text("No Mods").foregroundStyle(.secondary)
            }
            ForEach(mods, id: \.entry.id) { item in
                ModToggle(model: model.mods, item: item) { confirmingMod = $0 }
            }
            Button(action: showMods) {
                #if os(macOS)
                Label("Manage Mods…", systemImage: "puzzlepiece.extension")
                #else
                Label("Manage Mods", systemImage: "puzzlepiece.extension")
                #endif
            }
            .controllerFocus(action: showMods)
        }
    }
}
